package server

import "../cancellation"
import "../machine"
import "../sema"
import "../service"
import "../snapshot"
import "../syntax"
import "../tasks"
import "../trace"
import "../workspace"
import "core:os"
import "core:strings"
import "core:time"

@(private = "file")
LONGEST_SLICE :: 2 * time.Millisecond

@(private)
Loading :: struct {
	server:      ^Server,
	view:        ^snapshot.View,
	paths:       [dynamic]string,
	directories: [dynamic]Unloaded,
	next:        int,
	prepared:    int,
	files:       [dynamic]Unresolved,
	next_file:   int,
}

@(private = "file")
Unloaded :: struct {
	path:          string,
	configuration: int,
}

@(private = "file")
Unresolved :: struct {
	path:          string,
	file:          syntax.File_Id,
	configuration: int,
	declaration:   int,
}

@(private)
load_later :: proc(state: ^State, path: string) {
	append(&state.opened, strings.clone(path))
}

@(private)
load_ahead :: proc(server: ^Server) {
	state := &server.state
	if state.is_loading || len(state.opened) == 0 || state.phase != .Running {
		return
	}
	if machine.limits_now(&server.machine).pressure != .Plenty {
		forget_opened(state)
		return
	}
	loading := new(Loading)
	loading.server = server
	loading.paths = state.opened
	loading.directories = make([dynamic]Unloaded)
	loading.files = make([dynamic]Unresolved)
	state.opened = make([dynamic]string)
	state.is_loading = true
	submit_slice(loading)
}

@(private)
forget_opened :: proc(state: ^State) {
	for path in state.opened {
		delete(path)
	}
	clear(&state.opened)
}

@(private = "file")
submit_slice :: proc(loading: ^Loading) {
	server := loading.server
	loading.view = snapshot.retain(current_view(server))
	tasks.submit(&server.workers, .Background, load_slice, loading, discard_loading, .Requested)
}

@(private = "file")
load_slice :: proc(data: rawptr) {
	trace.zone("server: load slice")
	loading := (^Loading)(data)
	server := loading.server
	context.allocator = server.allocator
	started := time.tick_now()
	stop: cancellation.Token
	for path in loading.paths {
		find_imports(loading, path)
		delete(path)
	}
	clear(&loading.paths)
	for loading.prepared < len(loading.directories) && time.tick_since(started) < LONGEST_SLICE {
		prepare(loading.view, loading.directories[loading.prepared])
		loading.prepared += 1
	}
	for has_work(loading) && !cancellation.is_cancelled(&stop) && time.tick_since(started) < LONGEST_SLICE {
		if !load_group(loading, started, &stop) {
			break
		}
	}
	snapshot.release(loading.view)
	loading.view = nil
	deliver(&server.inbox, {call = {continue_loading, discard_loading, loading}})
}

@(private = "file")
prepare :: proc(view: ^snapshot.View, unloaded: Unloaded) {
	files := snapshot.begin_files(view)
	defer snapshot.end_files(&files)
	for path in snapshot.package_files(view, unloaded.path) {
		if file := snapshot.hold_file(&files, path); file != nil {
			_ = syntax.tree(file)
		}
	}
}

@(private = "file")
has_work :: proc(loading: ^Loading) -> bool {
	return loading.next < len(loading.directories) || loading.next_file < len(loading.files)
}

@(private = "file")
load_group :: proc(loading: ^Loading, started: time.Tick, stop: ^cancellation.Token) -> bool {
	trace.zone("server: load group")
	is_resolving := loading.next == len(loading.directories)
	if !is_resolving && loading.next == loading.prepared {
		return false
	}
	configuration := loading.files[loading.next_file].configuration if is_resolving else loading.directories[loading.next].configuration
	view := snapshot.reconfigured(loading.view, configuration) if configuration != 0 else snapshot.retain(loading.view)
	defer snapshot.release(view)
	files := snapshot.begin_files(view)
	defer snapshot.end_files(&files)
	session := new(sema.Session, context.temp_allocator)
	session^ = sema.begin(&files, &loading.server.semantics, stop)
	defer sema.end(session)
	if !sema.take_ahead(session) {
		return false
	}
	if is_resolving {
		resolve_file(loading, session, view, started)
		return true
	}
	for loading.next < loading.prepared && loading.directories[loading.next].configuration == configuration && !cancellation.is_cancelled(stop) && time.tick_since(started) < LONGEST_SLICE {
		_ = sema.package_in(session, loading.directories[loading.next].path)
		loading.next += 1
	}
	return true
}

@(private = "file")
resolve_file :: proc(loading: ^Loading, session: ^sema.Session, view: ^snapshot.View, started: time.Tick) {
	unresolved := &loading.files[loading.next_file]
	file := snapshot.find_open_file(view, unresolved.path)
	is_done := file == nil || file.id != unresolved.file
	if !is_done {
		unresolved.declaration, is_done = sema.resolve_ahead(session, file, unresolved.declaration, time.tick_add(started, LONGEST_SLICE))
	}
	if is_done {
		loading.next_file += 1
	}
}

@(private = "file")
find_imports :: proc(loading: ^Loading, path: string) {
	trace.zone("server: find imports", path)
	file := snapshot.find_open_file(loading.view, path)
	if file == nil {
		return
	}
	settings := loading.view.settings
	configuration := configuration_reading(settings, file)
	append(&loading.files, Unresolved{path = strings.clone(path), file = file.id, configuration = configuration})
	if directory, is_resolved := workspace.resolve_import(settings, "", "base:runtime", context.temp_allocator); is_resolved {
		append(&loading.directories, Unloaded{strings.clone(directory), configuration})
	}
	append(&loading.directories, Unloaded{strings.clone(os.dir(path)), configuration})
	for import_path in syntax.written_imports(file, context.temp_allocator) {
		if directory, is_resolved := workspace.resolve_import(settings, os.dir(path), import_path, context.temp_allocator); is_resolved {
			append(&loading.directories, Unloaded{strings.clone(directory), configuration})
		}
	}
}

@(private = "file")
configuration_reading :: proc(settings: ^workspace.Settings, file: ^syntax.File) -> int {
	name := os.base(file.path)
	tags := syntax.tree(file).tags[:]
	if workspace.belongs_to_target(name, tags, settings.target) {
		return 0
	}
	configuration, _ := workspace.configuration_for(settings, name, tags)
	return configuration
}

@(private = "file")
continue_loading :: proc(data: rawptr, owner: ^service.Owner) {
	loading := (^Loading)(data)
	server := loading.server
	if has_work(loading) && machine.limits_now(&server.machine).pressure == .Plenty {
		submit_slice(loading)
		return
	}
	server.state.is_loading = false
	discard_loading(loading)
}

@(private = "file")
discard_loading :: proc(data: rawptr) {
	loading := (^Loading)(data)
	context.allocator = loading.server.allocator
	if loading.view != nil {
		snapshot.release(loading.view)
	}
	for path in loading.paths {
		delete(path)
	}
	delete(loading.paths)
	for directory in loading.directories {
		delete(directory.path)
	}
	delete(loading.directories)
	for unresolved in loading.files {
		delete(unresolved.path)
	}
	delete(loading.files)
	free(loading)
}
