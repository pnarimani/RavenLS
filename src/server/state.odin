package server

import "../arenas"
import "../lsp"
import "../request"
import "../syntax"
import "../tasks"
import "../workspace"
import "core:mem/virtual"
import "core:os"
import "core:strings"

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
	client:    request.Client,
	roots:     []string,
	settings:  ^workspace.Settings,
	documents: map[string]^Document,
	view:      ^workspace.View,
}

@(private)
init_state :: proc(server: ^Server) {
	server.state.exit_code = 1
	server.state.documents = make(map[string]^Document)
}

@(private)
own_state :: proc(server: ^Server) {
	context.allocator = server.allocator
	batch := make([dynamic]Incoming, 0, 64)
	defer delete(batch)

	for server.state.phase != .Exited && take_all(&server.inbox, &batch) {
		for incoming in batch {
			if server.state.phase == .Exited {
				arenas.release(&server.messages, incoming.arena)
				continue
			}
			receive(server, incoming)
		}
		if server.state.phase != .Exited && is_empty(&server.inbox) {
			parse_ahead(server)
		}
		free_all(context.temp_allocator)
	}

	cancel_all(&server.running, .Cancelled)
	tasks.stop(&server.workers)
	destroy_state(server)
}

@(private = "file")
destroy_state :: proc(server: ^Server) {
	state := &server.state
	drop_view(state)
	for _, document in state.documents {
		destroy_document(document)
	}
	delete(state.documents)
	workspace.destroy_sources(&server.sources)
	if state.settings != nil {
		workspace.release_settings(state.settings)
	}
	virtual.arena_destroy(&state.arena)
}

@(private = "file")
receive :: proc(server: ^Server, incoming: Incoming) {
	allocator := virtual.arena_allocator(incoming.arena)
	message, problem := lsp.parse_message(incoming.body, allocator)
	is_handed_over: bool
	if problem != .None {
		send(server, lsp.encode_error(message.id, problem, "the message is not a valid JSON-RPC 2.0 message", allocator))
	} else {
		switch message.kind {
		case .Request:
			is_handed_over = receive_request(server, message, incoming.arena)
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
receive_request :: proc(server: ^Server, message: lsp.Message, arena: ^virtual.Arena) -> (is_handed_over: bool) {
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
		method, is_known := server.methods[message.method]
		if !is_known {
			explanation := strings.concatenate({"this server does not support ", message.method})
			send(server, lsp.encode_error(message.id, .Method_Not_Found, explanation))
			return
		}
		start_job(server, method, message, arena)
		return true
	}
	return
}

@(private = "file")
receive_notification :: proc(server: ^Server, message: lsp.Message, arena: ^virtual.Arena) {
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
			file_changed_on_disk(server, params.text_document.uri)
		}
	case "workspace/didChangeWatchedFiles":
		params: lsp.Did_Change_Watched_Files_Params
		if lsp.decode(message.params, &params, allocator) {
			for change in params.changes {
				file_changed_on_disk(server, change.uri)
			}
		}
	}
}

@(private = "file")
initialize :: proc(server: ^Server, message: lsp.Message) {
	state := &server.state
	session := virtual.arena_allocator(&state.arena)
	params: lsp.Initialize_Params
	if !lsp.decode(message.params, &params, session) {
		send(server, lsp.encode_error(message.id, .Invalid_Params, "the initialize parameters are malformed"))
		return
	}
	state.client.capabilities = params.capabilities
	for encoding in params.capabilities.general.position_encodings {
		if encoding == "utf-8" {
			state.client.encoding = .Utf8
		}
	}

	roots := make([dynamic]string, session)
	for folder in params.workspace_folders {
		if path, is_file := workspace.path_from_uri(folder.uri, session); is_file {
			append(&roots, path)
		}
	}
	if root_uri, has_root := params.root_uri.?; has_root && len(roots) == 0 {
		if path, is_file := workspace.path_from_uri(root_uri, session); is_file {
			append(&roots, path)
		}
	}
	state.roots = roots[:]
	state.settings = workspace.load_settings(&server.messages, state.roots)
	state.phase = .Running

	result := lsp.Initialize_Result {
		server_info = {"odinls", VERSION},
		capabilities = {
			position_encoding = "utf-8" if state.client.encoding == .Utf8 else "utf-16",
			text_document_sync = {open_close = true, change = .Incremental, save = true},
		},
	}
	for feature in server.options.features {
		if feature.advertise != nil {
			feature.advertise(&result.capabilities, &state.client)
		}
	}
	send(server, lsp.encode_result(message.id, result))
}

@(private = "file")
finish_initialization :: proc(server: ^Server) {
	show_problems(server, server.state.settings)
	if !server.state.client.capabilities.workspace.did_change_watched_files.dynamic_registration {
		return
	}
	watchers := []lsp.File_System_Watcher{{"**/*.odin"}, {"**/" + workspace.CONFIG_NAME}}
	registrations := []lsp.Registration{{"odinls/watch", "workspace/didChangeWatchedFiles", {watchers}}}
	send(server, lsp.encode_request("odinls/watch", "client/registerCapability", lsp.Registration_Params{registrations}, context.temp_allocator))
}

@(private = "file")
show_problems :: proc(server: ^Server, settings: ^workspace.Settings) {
	for problem in settings.problems {
		show_message(server, .Warning, problem)
	}
}

@(private = "file")
file_changed_on_disk :: proc(server: ^Server, uri: string) {
	path, _ := workspace.path_from_uri(uri, context.temp_allocator)
	workspace.forget_source(&server.sources, path)
	if os.base(path) == workspace.CONFIG_NAME {
		reload_settings(server)
	}
}

@(private = "file")
reload_settings :: proc(server: ^Server) {
	state := &server.state
	settings := workspace.load_settings(&server.messages, state.roots)
	show_problems(server, settings)
	if !settings.is_readable {
		workspace.release_settings(settings)
		return
	}
	workspace.release_settings(state.settings)
	state.settings = settings
	drop_view(state)
}

@(private)
drop_view :: proc(state: ^State) {
	if state.view != nil {
		workspace.release_view(state.view)
		state.view = nil
	}
}

@(private)
current_view :: proc(server: ^Server) -> ^workspace.View {
	state := &server.state
	if state.view == nil {
		open_files := make([]^syntax.File, len(state.documents), context.temp_allocator)
		i := 0
		for _, document in state.documents {
			open_files[i] = current_file(server, document)
			i += 1
		}
		state.view = workspace.create_view(state.settings, open_files, &server.sources, server.allocator)
	}
	return state.view
}
