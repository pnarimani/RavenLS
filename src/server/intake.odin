package server

import "../files"
import "../machine"
import "../request"
import "../service"
import "../snapshot"
import "../tasks"
import "../trace"
import "../workspace"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:time"

@(private = "file")
VERIFY_UNWATCHED :: 2 * time.Second
@(private = "file")
VERIFY_WHILE_WATCHED :: 60 * time.Second
@(private = "file")
VERIFY_LIBRARIES :: 30 * time.Second

@(private)
Intake :: struct {
	reported:      int,
	applied:       int,
	is_reading:    bool,
	is_checking:   bool,
	batches:       int,
	verifications: int,
	holds_batches: bool,
	started:       i64,
	wake_posted:   bool,
	scan:          int,
	scans_left:    int,
	parked:        [dynamic]Parked,
	saved:         [dynamic]string,
	dirty:         [dynamic]^Document,
	watcher:       ^files.Watcher,
	verified:      time.Tick,
	must_verify:   bool,
	libraries:     time.Tick,
	during_scan:   [dynamic]files.Pending,
}

@(private)
Parked :: struct {
	job:   ^Job,
	needs: int,
}

@(private)
Changes :: struct {
	server:        ^Server,
	root:          ^files.Root,
	settings:      ^workspace.Settings,
	arena:         virtual.Arena,
	walk:          files.Walk,
	pending:       []files.Pending,
	paths:         []string,
	folders:       []bool,
	exists:        []bool,
	covers:        int,
	verifies:      bool,
	after:         int,
	number:        int,
	libraries:     bool,
	is_waited_for: bool,
	next:          ^files.Root,
	changed:       []string,
}

@(private)
Scan :: struct {
	server:    ^Server,
	settings:  ^workspace.Settings,
	directory: string,
	arena:     virtual.Arena,
	walk:      files.Walk,
	number:    int,
}

@(private)
init_intake :: proc(server: ^Server) {
	intake := &server.intake
	intake.parked = make([dynamic]Parked, server.allocator)
	intake.saved = make([dynamic]string, server.allocator)
	intake.dirty = make([dynamic]^Document, server.allocator)
	intake.during_scan = make([dynamic]files.Pending, server.allocator)
	intake.started = time.time_to_unix_nano(time.now())
	server.store.data = server
	server.store.arrived = proc(data: rawptr) {
		server := (^Server)(data)
		if _, woke := sync.atomic_compare_exchange_strong(&server.intake.wake_posted, false, true); woke {
			deliver(&server.inbox, {call = {woken, forget_wake, server}})
		}
	}
}

@(private)
watch_disk :: proc(server: ^Server) {
	if !server.options.watches_disk {
		return
	}
	server.intake.watcher = files.restart_watcher(server.intake.watcher, &server.store, directories_to_scan(server.state.settings), server.allocator)
}

@(private)
note_activity :: proc(server: ^Server) {
	intake := &server.intake
	is_watched := files.is_watching(intake.watcher) || server.state.client.capabilities.workspace.did_change_watched_files.dynamic_registration
	reading := machine.limits_now(&server.machine)
	interval := VERIFY_WHILE_WATCHED if is_watched else VERIFY_UNWATCHED
	if reading.pressure != .Critical && time.tick_since(intake.verified) >= interval {
		intake.must_verify = true
	}
}

@(private = "file")
forget_reports_during_scan :: proc(server: ^Server) {
	for waiting in server.intake.during_scan {
		delete(waiting.path, server.allocator)
	}
	clear(&server.intake.during_scan)
}

@(private = "file")
directories_to_scan :: proc(settings: ^workspace.Settings) -> []string {
	directories := make([dynamic]string, context.temp_allocator)
	append(&directories, ..settings.roots)
	for collection in settings.collections {
		if !slice.contains(directories[:], collection.path) {
			append(&directories, collection.path)
		}
	}
	return directories[:]
}

@(private)
destroy_intake :: proc(server: ^Server) {
	intake := &server.intake
	for path in intake.saved {
		delete(path, server.allocator)
	}
	delete(intake.saved)
	forget_reports_during_scan(server)
	delete(intake.during_scan)
	delete(intake.parked)
	delete(intake.dirty)
}

@(private = "file")
woken :: proc(data: rawptr, owner: ^service.Owner) {
	sync.atomic_store(&(^Server)(data).intake.wake_posted, false)
}

@(private = "file")
forget_wake :: proc(data: rawptr) {}

@(private)
report_from_client :: proc(server: ^Server, path: string) {
	server.intake.reported += 1
	files.report(&server.store, path, true)
}

@(private)
wait_for_changes :: proc(server: ^Server, job: ^Job) -> bool {
	if server.intake.reported == server.intake.applied && !is_loading_settings(&server.state) {
		return false
	}
	append(&server.intake.parked, Parked{job, server.intake.reported})
	return true
}

@(private)
leave_intake :: proc(server: ^Server, job: ^Job) -> bool {
	for parked, i in server.intake.parked {
		if parked.job == job {
			ordered_remove(&server.intake.parked, i)
			return true
		}
	}
	return false
}

@(private)
release_parked :: proc(server: ^Server) {
	intake := &server.intake
	if is_loading_settings(&server.state) && server.state.phase == .Running {
		return
	}
	released := 0
	for waiting in intake.parked {
		if waiting.needs > intake.applied {
			break
		}
		request.replace_view(&waiting.job.ctx, snapshot.retain(current_view(server)))
		submit_job(waiting.job)
		released += 1
	}
	remove_range(&intake.parked, 0, released)
}

@(private)
start_intake :: proc(server: ^Server) {
	intake := &server.intake
	if server.state.phase != .Running {
		return
	}
	if !intake.is_reading && !intake.holds_batches && files.has_pending(&server.store) {
		intake.is_reading = true
		changes := new_changes(server)
		changes.covers = intake.reported
		changes.pending = files.take_pending(&server.store, virtual.arena_allocator(&changes.arena))
		tasks.submit(&server.workers, .Interactive, read_changes, changes, discard_changes)
	}
	if !intake.is_checking && intake.must_verify && !(intake.holds_batches && intake.is_reading) {
		intake.is_checking = true
		intake.must_verify = false
		intake.verified = time.tick_now()
		changes := new_changes(server)
		changes.verifies = true
		changes.after = intake.batches
		intake.verifications += 1
		changes.number = intake.verifications
		is_waited_for := len(server.waiting_for_verify) > 0
		changes.is_waited_for = is_waited_for
		changes.libraries = !is_waited_for && time.tick_since(intake.libraries) >= VERIFY_LIBRARIES
		if changes.libraries {
			intake.libraries = intake.verified
		}
		tasks.submit(&server.workers, .Interactive if is_waited_for else .Background, read_changes, changes, discard_changes)
	}
}

@(private = "file")
new_changes :: proc(server: ^Server) -> ^Changes {
	changes := new(Changes, server.allocator)
	changes.server = server
	changes.root = files.retain(server.state.root)
	changes.settings = workspace.retain_settings(server.state.settings)
	changes.walk.watcher = server.intake.watcher
	return changes
}

@(private = "file")
read_changes :: proc(data: rawptr) {
	trace.zone("server: read changes")
	changes := (^Changes)(data)
	server := changes.server
	allocator := virtual.arena_allocator(&changes.arena)
	given := make([]string, len(changes.pending), context.temp_allocator)
	rewritten := make([]bool, len(changes.pending), context.temp_allocator)
	lost := make([]bool, len(changes.pending), context.temp_allocator)
	for waiting, i in changes.pending {
		given[i] = waiting.path
		rewritten[i] = waiting.by_client
		lost[i] = waiting.was_lost
	}
	files.init_walk(&changes.walk, changes.settings.roots, changes.settings.excluded, &server.workers.stop_signal, allocator)
	changes.paths = files.gather(&changes.walk, changes.root, given, rewritten, lost)
	changes.folders = make([]bool, len(changes.paths), allocator)
	changes.exists = make([]bool, len(changes.paths), allocator)
	for path, i in changes.paths {
		if !strings.has_suffix(path, ".odin") {
			trace.count(.Stats)
			info, error := os.stat(path, context.temp_allocator)
			changes.exists[i] = error == nil
			changes.folders[i] = error == nil && info.type == .Directory
		}
	}
	if changes.verifies {
		files.verify(&changes.walk, changes.root, changes.libraries, &server.workers if changes.is_waited_for else nil)
	}
	changes.next, changes.changed = files.apply(changes.root, changes.walk.facts[:], false, allocator)
	deliver(&server.inbox, {call = {apply_changes, discard_changes, changes}})
}

@(private = "file")
discard_changes :: proc(data: rawptr) {
	changes := (^Changes)(data)
	files.release(changes.root)
	if changes.next != nil {
		files.release(changes.next)
	}
	workspace.release_settings(changes.settings)
	virtual.arena_destroy(&changes.arena)
	free(changes, changes.server.allocator)
}

@(private = "file")
apply_changes :: proc(data: rawptr, owner: ^service.Owner) {
	trace.zone("server: apply changes")
	changes := (^Changes)(data)
	defer discard_changes(data)
	server := changes.server
	state := &server.state
	intake := &server.intake
	if changes.verifies {
		intake.is_checking = false
		if changes.after != intake.batches {
			intake.must_verify = true
			intake.holds_batches = len(server.waiting_for_verify) > 0
			return
		}
		intake.holds_batches = false
	} else {
		intake.is_reading = false
		intake.batches += 1
	}
	revision_before := state.root.disk_revision
	changed := changes.changed
	is_same_disk := changes.next == nil && state.root.disk_revision == changes.root.disk_revision
	if state.root != changes.root && !is_same_disk {
		changed = adopt_facts(server, changes.walk.facts[:], false)
	} else if changes.next != nil {
		adopt_root(server, changes.next)
		changes.next = nil
	}

	told := make([dynamic]string, context.temp_allocator)
	seen := make(map[string]bool, context.temp_allocator)
	for path in changed {
		seen[path] = true
		append(&told, path)
	}
	if intake.scans_left > 0 {
		for path, i in changes.paths {
			append(&intake.during_scan, files.Pending{strings.clone(path, server.allocator), true, changes.pending[i].was_lost})
			if (strings.has_suffix(path, ".odin") || changes.folders[i] && !is_hidden_in_project(state.settings, path)) && path not_in seen {
				seen[path] = true
				append(&told, path)
			}
		}
	}
	knows_every_file := state.root.is_scanned && state.index != nil && !is_any_service_busy(server)
	reloads, is_reported_by_client := false, false
	for waiting, i in changes.pending {
		path := changes.paths[i]
		is_config := os.base(path) == workspace.CONFIG_NAME
		reloads ||= is_config && waiting.by_client
		is_reported_by_client ||= waiting.by_client
		is_code := is_config || strings.has_suffix(path, ".odin")
		if waiting.by_client && path not_in seen && (is_code || !is_hidden_in_project(state.settings, path) && (changes.folders[i] || !knows_every_file && !changes.exists[i])) {
			seen[path] = true
			append(&told, path)
		}
	}
	if is_reported_by_client || state.root.disk_revision != revision_before {
		workspace.forget_resolved_imports(state.settings)
	}
	if len(told) > 0 {
		tell_files_changed(server, told[:])
	}
	if !changes.verifies {
		for path in intake.saved {
			if document := state.documents[path]; document != nil {
				tell_document_saved(server, current_file(server, document))
			}
			delete(path, server.allocator)
		}
		clear(&intake.saved)
	}
	if intake.scans_left == 0 && (is_reported_by_client || state.root.disk_revision != revision_before) {
		tell_disk_advanced(server)
	}
	if reloads {
		request_settings(server)
	}
	if changes.verifies {
		resume_verified(server, changes.number)
	} else {
		intake.applied = changes.covers
		release_parked(server)
	}
}

@(private = "file")
is_hidden_in_project :: proc(settings: ^workspace.Settings, path: string) -> bool {
	for root in settings.roots {
		if inside, is_inside := workspace.inside_of(path, root); is_inside && (strings.has_prefix(inside, ".") || strings.contains(inside, "/.") || strings.contains(inside, `\.`)) {
			return true
		}
	}
	return false
}

@(private = "file")
adopt_facts :: proc(server: ^Server, facts: []files.Fact, marks_scanned: bool) -> []string {
	state := &server.state
	next, changed := files.apply(state.root, facts, marks_scanned, context.temp_allocator)
	if next != nil {
		adopt_root(server, next)
	}
	return changed
}

@(private = "file")
adopt_root :: proc(server: ^Server, next: ^files.Root) {
	files.release(server.state.root)
	server.state.root = next
	drop_view(&server.state)
}

@(private)
start_scan :: proc(server: ^Server) {
	intake := &server.intake
	settings := server.state.settings
	intake.scan += 1
	watch_disk(server)
	intake.verified = time.tick_now()
	directories := directories_to_scan(settings)
	forget_reports_during_scan(server)
	intake.libraries = time.tick_now()
	intake.scans_left = len(directories)
	for directory in directories {
		scan := new(Scan, server.allocator)
		scan.server = server
		scan.settings = workspace.retain_settings(settings)
		scan.number = intake.scan
		scan.directory = strings.clone(directory, virtual.arena_allocator(&scan.arena))
		scan.walk.watcher = server.intake.watcher
		tasks.submit(&server.workers, .Slow, scan_directory, scan, discard_scan)
	}
}

@(private = "file")
scan_directory :: proc(data: rawptr) {
	trace.zone("server: scan")
	scan := (^Scan)(data)
	server := scan.server
	files.init_walk(&scan.walk, scan.settings.roots, scan.settings.excluded, &server.workers.stop_signal, virtual.arena_allocator(&scan.arena))
	files.scan(&scan.walk, scan.directory)
	deliver(&server.inbox, {call = {apply_scan, discard_scan, scan}})
}

@(private = "file")
discard_scan :: proc(data: rawptr) {
	scan := (^Scan)(data)
	workspace.release_settings(scan.settings)
	virtual.arena_destroy(&scan.arena)
	free(scan, scan.server.allocator)
}

@(private = "file")
apply_scan :: proc(data: rawptr, owner: ^service.Owner) {
	trace.zone("server: apply scan")
	scan := (^Scan)(data)
	defer discard_scan(data)
	server := scan.server
	if scan.number != server.intake.scan {
		return
	}
	server.intake.scans_left -= 1
	for fact in scan.walk.facts {
		for file in fact.files {
			if strings.has_suffix(file.path, ".odin") && file.stamp.seconds * 1_000_000_000 + file.stamp.nanoseconds > server.intake.started {
				append(&server.intake.during_scan, files.Pending{strings.clone(file.path, server.allocator), true, false})
			}
		}
	}
	adopt_facts(server, scan.walk.facts[:], server.intake.scans_left == 0)
	if server.intake.scans_left == 0 {
		if len(server.intake.during_scan) == 0 {
			tell_disk_advanced(server)
		}
		for waiting in server.intake.during_scan {
			files.report(&server.store, waiting.path, waiting.by_client, waiting.was_lost)
		}
		forget_reports_during_scan(server)
	}
}
