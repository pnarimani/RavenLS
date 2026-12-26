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
}

@(private = "file")
Unloaded :: struct {
	path:          string,
	configuration: int,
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
	for loading.next < len(loading.directories) && time.tick_since(started) < LONGEST_SLICE {
		load_group(loading, started, &stop)
	}
	snapshot.release(loading.view)
	loading.view = nil
	deliver(&server.inbox, {call = {continue_loading, discard_loading, loading}})
}

@(private = "file")
load_group :: proc(loading: ^Loading, started: time.Tick, stop: ^cancellation.Token) {
	trace.zone("server: load group")
	configuration := loading.directories[loading.next].configuration
	view := snapshot.reconfigured(loading.view, configuration) if configuration != 0 else snapshot.retain(loading.view)
	defer snapshot.release(view)
	files := snapshot.begin_files(view)
	defer snapshot.end_files(&files)
	session := new(sema.Session, context.temp_allocator)
	session^ = sema.begin(&files, &loading.server.semantics, stop)
	defer sema.end(session)
	for loading.next < len(loading.directories) && loading.directories[loading.next].configuration == configuration && time.tick_since(started) < LONGEST_SLICE {
		_ = sema.package_in(session, loading.directories[loading.next].path)
		loading.next += 1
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
	if loading.next < len(loading.directories) && machine.limits_now(&server.machine).pressure == .Plenty {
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
	free(loading)
}
