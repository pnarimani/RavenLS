package checking

import "../../compiler"
import "../../arenas"
import "../../cancellation"
import "../../lsp"
import "../../machine"
import "../../service"
import "../../snapshot"
import "../../syntax"
import "../../threads"
import "../../trace"
import "../../workspace"
import "base:runtime"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sync"
import "core:time"

SERVICE := service.Service {
	name             = "checking",
	start            = start,
	settings_changed = settings_changed,
	document_changed = document_changed,
	document_saved   = document_saved,
	files_changed    = files_changed,
	index_changed    = index_changed,
	stop             = stop,
}

TYPING_PAUSE :: 300 * time.Millisecond
LONGEST_TYPING_PAUSE :: 2 * time.Second
PLUGGED_IN_PAUSE :: 150 * time.Millisecond
OPENING_PAUSE :: 20 * time.Millisecond
PARALLEL_CHECKS :: 4

@(private)
Window :: struct {
	from, until: time.Tick,
}

@(private)
Checking :: struct {
	host:              ^service.Host,
	open_files:        map[string]Open_File,
	is_refresh_posted: bool,

	mutex:             sync.Mutex,
	events_arrived:    sync.Cond,
	events:            [dynamic]Event,
	is_publisher_done: bool,
	request_arrived:   sync.Cond,
	request:           Request,
	is_stopping:       bool,
	stop:              cancellation.Token,
	interrupt:         cancellation.Token,
	has_news:          cancellation.Token,
	slots:             [PARALLEL_CHECKS]compiler.Process_Slot,
	spared:            [PARALLEL_CHECKS]Window,
	durations:         map[string]time.Duration,
	help_slot:         compiler.Process_Slot,
	elsewhere_slot:    compiler.Process_Slot,

	results:           arenas.Pool,
	publisher:         ^threads.Thread,
	runner:            ^threads.Thread,
	greyer:            ^threads.Thread,
	greying:           Greying,
}

@(private)
Open_File :: struct {
	file:      ^syntax.File,
	is_edited: bool,
}

@(private)
Request :: struct {
	view:                 ^snapshot.View,
	due:                  time.Tick,
	paths:                map[string]bool,
	has_changed_settings: bool,
	asked:                trace.Moment,
}

@(private)
start :: proc(host: ^service.Host) -> rawptr {
	context.allocator = host.allocator
	checking := new(Checking)
	checking.host = host
	checking.open_files = make(map[string]Open_File)
	checking.events = make([dynamic]Event)
	checking.durations = make(map[string]time.Duration)
	checking.request.paths = make(map[string]bool)
	checking.greying.wanted = make(map[string]Wanted)
	checking.greying.constants = make(map[string]u64)
	checking.greying.analysed = make(map[string]Analysed)
	arenas.init(&checking.results, PROBLEM_ARENA_LIMITS)
	checking.publisher = threads.start(checking, publish_events)
	checking.runner = threads.start(checking, run_requests)
	checking.greyer = threads.start(checking, run_greying)
	return checking
}

@(private)
stop :: proc(data: rawptr) {
	checking := (^Checking)(data)
	context.allocator = checking.host.allocator
	cancellation.cancel(&checking.stop)
	compiler.cancel_process(&checking.help_slot)
	compiler.cancel_process(&checking.elsewhere_slot)

	{
		sync.guard(&checking.mutex)
		checking.is_stopping = true
		cancellation.cancel(&checking.has_news)
		interrupt(checking)
	}
	sync.signal(&checking.request_arrived)
	sync.signal(&checking.greying.arrived)
	threads.destroy(checking.runner)
	threads.destroy(checking.greyer)

	{
		sync.guard(&checking.mutex)
		checking.is_publisher_done = true
	}
	sync.signal(&checking.events_arrived)
	threads.destroy(checking.publisher)

	for event in checking.events {
		destroy_event(checking, event)
	}
	delete(checking.events)
	destroy_request(checking.request)
	destroy_greying(&checking.greying)
	for directory in checking.durations {
		delete(directory)
	}
	delete(checking.durations)
	for _, shown in checking.open_files {
		syntax.release(shown.file)
	}
	delete(checking.open_files)
	arenas.destroy(&checking.results)
	free(checking)
}

@(private)
destroy_request :: proc(request: Request) {
	if request.view != nil {
		snapshot.release(request.view)
	}
	for path in request.paths {
		delete(path)
	}
	delete(request.paths)
}

@(private)
settings_changed :: proc(data: rawptr, owner: ^service.Owner, settings: ^workspace.Settings) {
	checking := (^Checking)(data)
	outdate_analyses(checking)
	grey_open_files(checking, service.current_view(owner))
	view := snapshot.retain(service.current_view(owner))
	sync.guard(&checking.mutex)
	checking.request.has_changed_settings = true
	interrupt(checking)
	schedule(checking, view, OPENING_PAUSE)
}

@(private)
document_changed :: proc(data: rawptr, owner: ^service.Owner, file: ^syntax.File) {
	checking := (^Checking)(data)
	if !is_odin_code(file.path) {
		return
	}
	post_event(checking, {kind = .Shown, file = syntax.retain(file)})
	previous, was_open := checking.open_files[file.path]
	is_edit := was_open && previous.file.text != file.text
	delete_key(&checking.open_files, file.path)
	checking.open_files[file.path] = {syntax.retain(file), is_edit || previous.is_edited}
	if !was_open || previous.file.version != file.version {
		if was_open {
			grey_typed_file(checking, service.current_view(owner), file.path)
		} else {
			grey_open_files(checking, service.current_view(owner))
		}
		request_check(checking, service.current_view(owner), file.path, is_edit)
	}
	if was_open {
		syntax.release(previous.file)
	}
}

@(private)
document_saved :: proc(data: rawptr, owner: ^service.Owner, file: ^syntax.File) {
	if is_odin_code(file.path) {
		grey_open_files((^Checking)(data), service.current_view(owner))
		request_check((^Checking)(data), service.current_view(owner), file.path, false)
	}
}

@(private)
files_changed :: proc(data: rawptr, owner: ^service.Owner, paths: []string) {
	checking := (^Checking)(data)
	is_code := false
	{
		sync.guard(&checking.mutex)
		for path in paths {
			if is_odin_code(path) {
				add_path(checking, path, false)
				is_code = true
			}
		}
	}
	if is_code && !checking.is_refresh_posted {
		checking.is_refresh_posted = true
		refresh := new(Refresh, checking.host.allocator)
		refresh^ = {checking, checking.host}
		service.post_to_owner(checking.host, refresh_view, refresh, forget_refresh)
	}
}

@(private)
index_changed :: proc(data: rawptr, owner: ^service.Owner) {
	outdate_analyses((^Checking)(data))
	follow_coroutines((^Checking)(data), service.current_view(owner))
}

@(private = "file")
Refresh :: struct {
	checking: ^Checking,
	host:     ^service.Host,
}

@(private = "file")
refresh_view :: proc(refresh: ^Refresh, owner: ^service.Owner) {
	checking := refresh.checking
	context.allocator = checking.host.allocator
	forget_refresh(refresh)
	checking.is_refresh_posted = false
	view := service.current_view(owner)
	closed := make([dynamic]Open_File, context.temp_allocator)
	for path, shown in checking.open_files {
		if snapshot.find_open_file(view, path) == nil {
			append(&closed, shown)
		}
	}
	for shown in closed {
		delete_key(&checking.open_files, shown.file.path)
		forget_constants(checking, shown.file.path)
		post_event(checking, {kind = .Closed, file = syntax.retain(shown.file)})
	}
	grey_open_files(checking, view)
	snapshot.retain(view)
	sync.guard(&checking.mutex)
	for shown in closed {
		add_path(checking, shown.file.path, shown.is_edited)
		syntax.release(shown.file)
	}
	if len(closed) > 0 {
		interrupt(checking)
	}
	schedule(checking, view, OPENING_PAUSE)
}

@(private = "file")
forget_refresh :: proc(refresh: ^Refresh) {
	free(refresh, refresh.host.allocator)
}

@(private = "file")
request_check :: proc(checking: ^Checking, view: ^snapshot.View, path: string, is_edit: bool) {
	snapshot.retain(view)
	sync.guard(&checking.mutex)
	add_path(checking, path, is_edit)
	if is_edit {
		interrupt(checking, spares_nearly_done = true)
	}
	schedule(checking, view, typing_pause(view.settings, machine.power_now(checking.host.machine), checking.durations[os.dir(path)]) if is_edit else OPENING_PAUSE)
}

typing_pause :: proc(settings: ^workspace.Settings, power: machine.Power, last_run := time.Duration(0)) -> time.Duration {
	if power == .Plugged_In {
		return settings.check_delay.plugged_in.? or_else PLUGGED_IN_PAUSE
	}
	return settings.check_delay.battery.? or_else clamp(2 * last_run, TYPING_PAUSE, LONGEST_TYPING_PAUSE)
}

@(private = "file")
add_path :: proc(checking: ^Checking, path: string, is_edited: bool) {
	if path not_in checking.request.paths {
		checking.request.paths[strings.clone(path, checking.host.allocator)] = is_edited
	} else if is_edited {
		checking.request.paths[path] = true
	}
}

@(private = "file")
schedule :: proc(checking: ^Checking, view: ^snapshot.View, pause: time.Duration) {
	request := &checking.request
	due := time.tick_add(time.tick_now(), pause)
	if request.view != nil {
		snapshot.release(request.view)
		if time.tick_diff(due, request.due) > 0 {
			due = request.due
		}
	}
	request.view = view
	request.due = due
	request.asked = trace.now()
	cancellation.cancel(&checking.has_news)
	compiler.cancel_process(&checking.elsewhere_slot)
	sync.signal(&checking.request_arrived)
}

@(private = "file")
interrupt :: proc(checking: ^Checking, spares_nearly_done := false) {
	cancellation.cancel(&checking.interrupt)
	now := time.tick_now()
	for &slot, i in checking.slots {
		window := checking.spared[i]
		is_nearly_done := window != {} && time.tick_diff(window.from, now) > 0 && time.tick_diff(now, window.until) > 0
		if !spares_nearly_done || !is_nearly_done {
			compiler.cancel_process(&slot)
		}
	}
}

@(private)
is_odin_code :: proc(path: string) -> bool {
	return strings.has_suffix(path, ".odin") || !os.is_absolute_path(path)
}

@(private)
Event_Kind :: enum {
	Shown,
	Closed,
	Removed,
	Checked,
	Checked_Elsewhere,
	Kept,
	Forgotten,
	Settled,
	Greyed,
	Followed,
}

@(private)
Event :: struct {
	kind:          Event_Kind,
	file:          ^syntax.File,
	path:          string,
	result:        Result,
	keeps_library: bool,
	newest_seen:   syntax.File_Id,
	inactive:      service.Inactive_Code,
	coroutines:    service.Coroutine_Problems,
	message:       string,
	asked:         trace.Moment,
}

@(private)
post_event :: proc(checking: ^Checking, event: Event) {
	{
		sync.guard(&checking.mutex)
		append(&checking.events, event)
	}
	sync.signal(&checking.events_arrived)
}

@(private)
destroy_event :: proc(checking: ^Checking, event: Event) {
	if event.file != nil {
		syntax.release(event.file)
	}
	for reported in event.result.files {
		syntax.release(reported.file)
	}
	if event.result.arena != nil {
		arenas.release(&checking.results, event.result.arena)
	}
}

@(private = "file")
publish_events :: proc(checking: ^Checking) {
	context.allocator = checking.host.allocator
	threads.set_urgency(.Interactive)
	trace.name_thread("publisher")
	board: Board
	init_board(&board, checking.host.client, checking.host, proc(data: rawptr, params: lsp.Publish_Diagnostics_Params) {
		service.notify((^service.Host)(data), "textDocument/publishDiagnostics", params)
	})
	defer destroy_board(&board)
	if checking.host.machine != nil {
		board.account = &checking.host.machine.account
	}
	batch := make([dynamic]Event)
	defer delete(batch)
	for take_events(checking, &batch) {
		for event, i in batch {
			if event.kind != .Shown || !is_shown_again(batch[i + 1:], event.file.path) {
				handle_event(&board, event)
			}
			destroy_event(checking, event)
		}
		free_all(context.temp_allocator)
	}
}

@(private = "file")
take_events :: proc(checking: ^Checking, batch: ^[dynamic]Event) -> bool {
	clear(batch)
	sync.guard(&checking.mutex)
	for len(checking.events) == 0 {
		if checking.is_publisher_done {
			return false
		}
		trace.zone("idle")
		sync.wait(&checking.events_arrived, &checking.mutex)
	}
	checking.events, batch^ = batch^, checking.events
	return true
}

@(private = "file")
is_shown_again :: proc(later: []Event, path: string) -> bool {
	for event in later {
		if event.kind == .Shown && event.file.path == path {
			return true
		}
	}
	return false
}

@(private = "file")
handle_event :: proc(board: ^Board, event: Event) {
	trace.zone("checking: handle event")
	switch event.kind {
	case .Shown:
		show_document(board, event.file)
	case .Closed:
		close_document(board, event.file.path)
	case .Removed:
		remove_file(board, event.path)
	case .Checked:
		apply_result(board, event.result)
		trace.note_since("checking: published after the last change, µs", event.asked)
	case .Checked_Elsewhere:
		apply_elsewhere(board, event.result)
	case .Kept:
		keep_only(board, event.result.covered, event.keeps_library)
	case .Forgotten:
		forget_findings(board)
	case .Settled:
		settle(board, event.newest_seen)
	case .Greyed:
		grey_out(board, event.path, event.inactive, event.message)
	case .Followed:
		warn_about_coroutines(board, event.path, event.coroutines)
	}
}

@(private)
begin_result :: proc(checking: ^Checking) -> (result: Result) {
	result.arena = arenas.acquire(&checking.results)
	return
}

@(private)
allocator_of :: proc(result: Result) -> runtime.Allocator {
	return virtual.arena_allocator(result.arena)
}
