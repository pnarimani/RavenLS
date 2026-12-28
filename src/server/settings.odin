package server

import "../files"
import "../lsp"
import "../service"
import "../tasks"
import "../trace"
import "../workspace"
import "core:mem/virtual"
import "core:slice"
import "core:strings"

@(private)
Settings_Load :: struct {
	server:   ^Server,
	arena:    virtual.Arena,
	roots:    []string,
	aliases:  [dynamic]workspace.Root_Alias,
	number:   int,
	settings: ^workspace.Settings,
}

@(private)
is_loading_settings :: proc(state: ^State) -> bool {
	return state.settings_requested != state.settings_applied
}

@(private)
request_settings :: proc(server: ^Server) {
	state := &server.state
	state.settings_requested += 1
	load := new(Settings_Load, server.allocator)
	load.server = server
	load.number = state.settings_requested
	allocator := virtual.arena_allocator(&load.arena)
	load.roots = make([]string, len(state.folders), allocator)
	load.aliases = make([dynamic]workspace.Root_Alias, allocator)
	for folder, i in state.folders {
		load.roots[i] = strings.clone(folder.canonical, allocator)
		if folder.canonical != folder.given {
			append(&load.aliases, workspace.Root_Alias{strings.clone(folder.given, allocator), load.roots[i]})
		}
	}
	tasks.submit(&server.workers, .Interactive, read_settings, load, discard_load)
}

@(private = "file")
read_settings :: proc(data: rawptr) {
	trace.zone("server: read settings")
	load := (^Settings_Load)(data)
	load.settings = workspace.load_settings(&load.server.messages, load.roots)
	deliver(&load.server.inbox, {call = {settings_read, discard_load, load}})
}

@(private = "file")
discard_load :: proc(data: rawptr) {
	load := (^Settings_Load)(data)
	if load.settings != nil {
		workspace.release_settings(load.settings)
	}
	virtual.arena_destroy(&load.arena)
	free(load, load.server.allocator)
}

@(private = "file")
settings_read :: proc(data: rawptr, owner: ^service.Owner) {
	load := (^Settings_Load)(data)
	defer discard_load(data)
	server := load.server
	state := &server.state
	if load.number != state.settings_requested {
		return
	}
	settings := load.settings
	load.settings = nil
	append(&load.aliases, ..settings.aliases)
	is_renamed := files.use_aliases(&server.store, load.aliases[:])
	state.settings_applied = load.number
	if state.phase == .Initializing {
		finish_initialize(server, settings)
		return
	}
	apply_settings(server, settings, is_renamed)
	release_parked(server)
}

@(private)
show_message :: proc(server: ^Server, type: lsp.Message_Type, message: string) {
	send(server, lsp.encode_notification("window/showMessage", lsp.Show_Message_Params{type, message}, context.temp_allocator))
}

@(private = "file")
holds_same_files :: proc(a, b: ^workspace.Settings) -> bool {
	return a.odin_root == b.odin_root && slice.equal(a.roots, b.roots) && slice.equal(a.excluded, b.excluded) && slice.equal(a.collections, b.collections)
}

@(private = "file")
apply_settings :: proc(server: ^Server, settings: ^workspace.Settings, is_renamed: bool) {
	trace.zone("server: apply settings")
	state := &server.state
	show_problems(server, settings)
	if !settings.is_readable && slice.equal(settings.roots, state.settings.roots) {
		workspace.release_settings(settings)
		return
	}
	is_rescanned := is_renamed || !holds_same_files(state.settings, settings)
	workspace.release_settings(state.settings)
	state.settings = settings
	drop_view(state)
	if is_rescanned {
		previous := state.root
		state.root = files.create_root(&server.store, previous)
		files.release(previous)
		clear(&server.intake.dirty)
		for _, document in state.documents {
			append(&server.intake.dirty, document)
		}
	}
	for path in state.documents {
		load_later(state, path)
	}
	tell_settings_changed(server)
	if is_rescanned {
		start_scan(server)
	}
}

@(private)
show_problems :: proc(server: ^Server, settings: ^workspace.Settings) {
	for problem in settings.problems {
		show_message(server, .Warning, problem)
	}
}
