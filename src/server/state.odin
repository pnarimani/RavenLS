package server

import "../arenas"
import "../index"
import "../lsp"
import "../request"
import "../sema"
import "../snapshot"
import "../syntax"
import "../tasks"
import "../threads"
import "../trace"
import "../workspace"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

@(private)
Phase :: enum {
	Created,
	Running,
	Shut_Down,
	Exited,
}

@(private)
State :: struct {
	phase:     Phase,
	exit_code: int,
	arena:     virtual.Arena,
	client:    lsp.Client,
	folders:   [dynamic]workspace.Root_Alias,
	settings:  ^workspace.Settings,
	documents: map[string]^Document,
	listings:  ^workspace.Listings,
	index:     ^index.Snapshot,
	view:      ^snapshot.View,
	opened:     [dynamic]string,
	is_loading: bool,
}

@(private)
init_state :: proc(server: ^Server) {
	server.state.exit_code = 1
	server.state.documents = make(map[string]^Document)
	server.state.folders = make([dynamic]workspace.Root_Alias)
	server.state.opened = make([dynamic]string)
}

@(private)
own_state :: proc(server: ^Server) {
	context.allocator = server.allocator
	threads.set_urgency(.Interactive)
	trace.name_thread("owner")
	batch := make([dynamic]Incoming, 0, 64)
	defer delete(batch)

	for server.state.phase != .Exited && take_all(&server.inbox, &batch) {
		for incoming in batch {
			started := time.tick_now() if trace.COUNTS else {}
			defer note_turn(started)
			switch {
			case server.state.phase == .Exited:
				discard(server, incoming)
			case incoming.call.run != nil:
				trace.zone("server: call")
				trace.note_since("server: waited for the owner, µs", incoming.arrived)
				owner := owner_of(server)
				incoming.call.run(incoming.call.data, &owner)
			case:
				receive(server, incoming)
			}
		}
		if server.state.phase != .Exited && is_empty(&server.inbox) {
			started := time.tick_now() if trace.COUNTS else {}
			defer note_turn(started)
			parse_ahead(server)
			load_ahead(server)
		}
		free_all(context.temp_allocator)
	}

	cancel_all(&server.running, .Cancelled)
	tasks.stop(&server.workers)
	discard_waiting(server)
	stop_services(server)
	discard_waiting(server)
	stop_watching(server)
	destroy_state(server)
}

@(private = "file")
note_turn :: proc(started: time.Tick) {
	when trace.COUNTS {
		trace.record_longest(.Longest_Owner_Turn, i64(time.tick_since(started) / time.Microsecond))
	}
}

@(private = "file")
discard_waiting :: proc(server: ^Server) {
	taken := make([dynamic]Incoming)
	defer delete(taken)
	for take_waiting(&server.inbox, &taken) {
		for incoming in taken {
			discard(server, incoming)
		}
	}
}

@(private = "file")
discard :: proc(server: ^Server, incoming: Incoming) {
	if incoming.call.run != nil {
		incoming.call.discard(incoming.call.data)
	} else {
		arenas.release(&server.messages, incoming.arena)
	}
}

@(private = "file")
destroy_state :: proc(server: ^Server) {
	state := &server.state
	drop_view(state)
	forget_opened(state)
	delete(state.opened)
	for _, document in state.documents {
		destroy_document(document)
	}
	delete(state.documents)
	for folder in state.folders {
		destroy_folder(folder)
	}
	delete(state.folders)
	drop_listings(state)
	if state.index != nil {
		index.release(state.index)
	}
	sema.destroy_cache(&server.semantics)
	workspace.destroy_sources(&server.sources)
	if state.settings != nil {
		workspace.release_settings(state.settings)
	}
	virtual.arena_destroy(&state.arena)
}

@(private = "file")
receive :: proc(server: ^Server, incoming: Incoming) {
	trace.zone("server: receive")
	trace.note_since("server: waited for the owner, µs", incoming.arrived)
	allocator := virtual.arena_allocator(incoming.arena)
	trace.begin("lsp: parse message")
	message, problem := lsp.parse_message(incoming.body, allocator)
	trace.end()
	is_handed_over: bool
	if problem != .None {
		send(server, lsp.encode_error(message.id, problem, "the message is not a valid JSON-RPC 2.0 message", allocator))
	} else {
		switch message.kind {
		case .Request:
			is_handed_over = receive_request(server, message, incoming.arena, incoming.arrived)
		case .Notification:
			receive_notification(server, message, incoming.arena)
		case .Response:
		}
	}
	if !is_handed_over {
		arenas.release(&server.messages, incoming.arena)
	}
}

@(private = "file")
receive_request :: proc(server: ^Server, message: lsp.Message, arena: ^virtual.Arena, arrived: trace.Moment) -> (is_handed_over: bool) {
	trace.zone("server: receive request", message.method)
	context.allocator = virtual.arena_allocator(arena)
	state := &server.state
	switch {
	case message.method == "initialize":
		if state.phase != .Created {
			send(server, lsp.encode_error(message.id, .Invalid_Request, "the server is already initialized"))
			return
		}
		initialize(server, message)
	case state.phase == .Created:
		send(server, lsp.encode_error(message.id, .Server_Not_Initialized, "the first request must be initialize"))
	case state.phase == .Shut_Down:
		send(server, lsp.encode_error(message.id, .Invalid_Request, "the server is shutting down"))
	case message.method == "shutdown":
		state.phase = .Shut_Down
		send(server, lsp.encode_result(message.id, nil))
	case:
		method, is_known := server.providers.methods[message.method]
		if !is_known {
			explanation := strings.concatenate({"this server does not support ", message.method})
			send(server, lsp.encode_error(message.id, .Method_Not_Found, explanation))
			return
		}
		if is_busy(&server.running) {
			send(server, lsp.encode_error(message.id, .Request_Failed, "too many requests are waiting"))
			return
		}
		start_job(server, method, message, arena, arrived)
		return true
	}
	return
}

@(private = "file")
receive_notification :: proc(server: ^Server, message: lsp.Message, arena: ^virtual.Arena) {
	trace.zone("server: receive notification", message.method)
	state := &server.state
	if message.method == "exit" {
		state.exit_code = 0 if state.phase == .Shut_Down else 1
		state.phase = .Exited
		return
	}
	if state.phase != .Running {
		return
	}
	allocator := virtual.arena_allocator(arena)
	switch message.method {
	case "initialized":
		finish_initialization(server)
	case "$/cancelRequest":
		params: lsp.Cancel_Params
		if lsp.decode(message.params, &params, allocator) {
			cancel_by_id(&server.running, params.id)
		}
	case "textDocument/didOpen":
		params: lsp.Did_Open_Params
		if lsp.decode(message.params, &params, allocator) {
			open_document(server, params.text_document)
		}
	case "textDocument/didChange":
		params: lsp.Did_Change_Params
		if lsp.decode(message.params, &params, allocator) {
			change_document(server, params)
		}
	case "textDocument/didClose":
		params: lsp.Text_Document_Params
		if lsp.decode(message.params, &params, allocator) {
			close_document(server, params.text_document.uri)
		}
	case "textDocument/didSave":
		params: lsp.Text_Document_Params
		if lsp.decode(message.params, &params, allocator) {
			file_changed_on_disk(server, path_of_uri(server, params.text_document.uri, context.temp_allocator))
			if document := find_document(server, params.text_document.uri); document != nil {
				tell_document_saved(server, current_file(server, document))
			}
		}
	case "workspace/didChangeWorkspaceFolders":
		params: lsp.Did_Change_Workspace_Folders_Params
		if lsp.decode(message.params, &params, allocator) {
			change_folders(server, params.event.added, params.event.removed)
		}
	case "workspace/didChangeWatchedFiles":
		params: lsp.Did_Change_Watched_Files_Params
		if lsp.decode(message.params, &params, allocator) {
			for path in changes_that_can_affect_code(server, params.changes) {
				file_changed_on_disk(server, path)
			}
		}
	}
}

@(private = "file")
initialize :: proc(server: ^Server, message: lsp.Message) {
	trace.zone("server: initialize")
	state := &server.state
	session := virtual.arena_allocator(&state.arena)
	params: lsp.Initialize_Params
	if !lsp.decode(message.params, &params, session) {
		send(server, lsp.encode_error(message.id, .Invalid_Params, "the initialize parameters are malformed"))
		return
	}
	state.client.capabilities = params.capabilities
	state.client.keeps_text = params.client_info.name == "Neovim"
	for encoding in params.capabilities.general.position_encodings {
		if encoding == "utf-8" {
			state.client.encoding = .Utf8
		}
	}

	for folder in params.workspace_folders {
		add_folder(server, folder.uri)
	}
	if root_uri, has_root := params.root_uri.?; has_root && len(params.workspace_folders) == 0 {
		add_folder(server, root_uri)
	}
	state.settings = load_settings(server)
	state.phase = .Running

	result := lsp.Initialize_Result {
		server_info = {"ravenls", VERSION},
		capabilities = {
			position_encoding = "utf-8" if state.client.encoding == .Utf8 else "utf-16",
			workspace = {workspace_folders = {supported = true, change_notifications = true}},
			text_document_sync = {open_close = true, change = .Incremental, save = true},
		},
	}
	request.advertise(server.providers, &result.capabilities, &state.client)
	send(server, lsp.encode_result(message.id, result))
	start_services(server)
}

@(private = "file")
finish_initialization :: proc(server: ^Server) {
	trace.zone("server: finish initialization")
	show_problems(server, server.state.settings)
	if !server.state.client.capabilities.workspace.did_change_watched_files.dynamic_registration {
		return
	}
	watchers := []lsp.File_System_Watcher{{glob_pattern = "**/*.odin"}, {glob_pattern = "**/" + workspace.CONFIG_NAME}, {glob_pattern = "**/*", kind = lsp.WATCH_CREATED | lsp.WATCH_DELETED}}
	registrations := []lsp.Registration{{"ravenls/watch", "workspace/didChangeWatchedFiles", {watchers}}}
	send(server, lsp.encode_request("ravenls/watch", "client/registerCapability", lsp.Registration_Params{registrations}, context.temp_allocator))
}

@(private = "file")
show_problems :: proc(server: ^Server, settings: ^workspace.Settings) {
	for problem in settings.problems {
		show_message(server, .Warning, problem)
	}
}

@(private = "file")
Change_Effect :: enum {
	None,
	Some,
	If_Code_Was_Under_It,
}

@(private = "file")
changes_that_can_affect_code :: proc(server: ^Server, changes: []lsp.File_Event) -> []string {
	directories := make(map[string]string, context.temp_allocator)
	paths := make([]string, len(changes), context.temp_allocator)
	effects := make([]Change_Effect, len(changes), context.temp_allocator)
	missing := make([dynamic]string, context.temp_allocator)
	for change, i in changes {
		paths[i] = path_of_change(server, &directories, change.uri)
		effects[i] = effect_of_change(server, paths[i])
		if effects[i] == .If_Code_Was_Under_It {
			append(&missing, paths[i])
		}
	}
	knows_every_file := server.state.index != nil && !is_any_service_busy(server)
	holding: map[string]bool
	if len(missing) > 0 && knows_every_file {
		holding = index.holding_directories(server.state.index, missing[:], context.temp_allocator)
	}
	affecting := make([dynamic]string, context.temp_allocator)
	for path, i in paths {
		switch effects[i] {
		case .None:
		case .Some:
			append(&affecting, path)
		case .If_Code_Was_Under_It:
			if !knows_every_file || path in holding {
				append(&affecting, path)
			}
		}
	}
	return affecting[:]
}

@(private = "file")
effect_of_change :: proc(server: ^Server, path: string) -> Change_Effect {
	if strings.has_suffix(path, ".odin") || os.base(path) == workspace.CONFIG_NAME {
		return .Some
	}
	for root in server.state.settings.roots {
		if inside, is_inside := workspace.inside_of(path, root); is_inside && (strings.has_prefix(inside, ".") || strings.contains(inside, "/.") || strings.contains(inside, `\.`)) {
			return .None
		}
	}
	trace.count(.Stats)
	if os.is_file(path) {
		return .None
	}
	trace.count(.Stats)
	if os.exists(path) || workspace.is_source_loaded(&server.sources, path) {
		return .Some
	}
	return .If_Code_Was_Under_It
}

@(private = "file")
path_of_change :: proc(server: ^Server, directories: ^map[string]string, uri: string) -> string {
	path, is_file := workspace.path_from_uri(uri, context.temp_allocator)
	return workspace.canonical_path_of_change(directories, path, context.temp_allocator) if is_file else path
}

@(private)
file_changed_on_disk :: proc(server: ^Server, path: string) {
	trace.zone("server: file changed on disk", path)
	workspace.forget_source(&server.sources, path)
	drop_view(&server.state)
	tell_file_changed(server, path)
	if os.base(path) == workspace.CONFIG_NAME {
		reload_settings(server)
	}
}

@(private = "file")
change_folders :: proc(server: ^Server, added, removed: []lsp.Workspace_Folder) {
	for folder in removed {
		remove_folder(server, folder.uri)
	}
	for folder in added {
		add_folder(server, folder.uri)
	}
	reload_settings(server)
}

@(private = "file")
add_folder :: proc(server: ^Server, uri: string) {
	given, is_file := workspace.path_from_uri(uri, context.temp_allocator)
	if _, is_known := find_folder(server, given); is_file && !is_known {
		canonical := workspace.canonical_path(given, context.temp_allocator)
		append(&server.state.folders, workspace.Root_Alias{strings.clone(given, server.allocator), strings.clone(canonical, server.allocator)})
	}
}

@(private = "file")
remove_folder :: proc(server: ^Server, uri: string) {
	given, _ := workspace.path_from_uri(uri, context.temp_allocator)
	if index, is_known := find_folder(server, given); is_known {
		destroy_folder(server.state.folders[index])
		ordered_remove(&server.state.folders, index)
	}
}

@(private = "file")
find_folder :: proc(server: ^Server, given: string) -> (index: int, ok: bool) {
	for folder, i in server.state.folders {
		if folder.given == given {
			return i, true
		}
	}
	return
}

@(private = "file")
destroy_folder :: proc(folder: workspace.Root_Alias) {
	delete(folder.given)
	delete(folder.canonical)
}

@(private = "file")
load_settings :: proc(server: ^Server) -> ^workspace.Settings {
	trace.zone("server: load settings")
	folders := server.state.folders[:]
	roots := make([]string, len(folders), context.temp_allocator)
	aliases := make([dynamic]workspace.Root_Alias, context.temp_allocator)
	for folder, i in folders {
		roots[i] = folder.canonical
		if folder.canonical != folder.given {
			append(&aliases, folder)
		}
	}
	settings := workspace.load_settings(&server.messages, roots)
	append(&aliases, ..settings.aliases)
	workspace.use_aliases(&server.sources, aliases[:])
	return settings
}

@(private = "file")
reload_settings :: proc(server: ^Server) {
	trace.zone("server: reload settings")
	state := &server.state
	settings := load_settings(server)
	show_problems(server, settings)
	if !settings.is_readable && slice.equal(settings.roots, state.settings.roots) {
		workspace.release_settings(settings)
		return
	}
	workspace.release_settings(state.settings)
	state.settings = settings
	drop_listings(state)
	drop_view(state)
	for path in state.documents {
		load_later(state, path)
	}
	tell_settings_changed(server)
}

@(private)
drop_listings :: proc(state: ^State) {
	if state.listings != nil {
		workspace.release_listings(state.listings)
		state.listings = nil
	}
}

@(private)
drop_view :: proc(state: ^State) {
	if state.view != nil {
		snapshot.release(state.view)
		state.view = nil
	}
}

@(private)
current_view :: proc(server: ^Server) -> ^snapshot.View {
	state := &server.state
	if state.view == nil {
		trace.zone("server: create view")
		open_files := make([]^syntax.File, len(state.documents), context.temp_allocator)
		open_paths := make([]string, len(state.documents), context.temp_allocator)
		i := 0
		for path, document in state.documents {
			open_files[i] = current_file(server, document)
			open_paths[i] = path
			i += 1
		}
		if state.listings == nil {
			state.listings = workspace.create_listings(&server.listings, state.settings.target, open_paths)
		}
		contents := snapshot.View {
			settings   = state.settings,
			open_files = open_files,
			listings   = state.listings,
			sources    = &server.sources,
			index      = state.index,
		}
		state.view = snapshot.create(contents, server.allocator)
	}
	return state.view
}
