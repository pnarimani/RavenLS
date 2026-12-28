package testkit

import "../../src/features"
import "../../src/lsp"
import "../../src/machine"
import "../../src/request"
import "../../src/server"
import "../../src/service"
import "../../src/text"
import "../../src/workspace"
import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:mem/virtual"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"

ANSWER_TIMEOUT :: 60 * time.Second

Transport :: struct {
	data:  rawptr,
	send:  proc(data: rawptr, body: string),
	close: proc(data: rawptr) -> (exit_code: int),
}

Client :: struct {
	t:            ^testing.T,
	arena:        virtual.Arena,
	allocator:    runtime.Allocator,
	transport:    Transport,
	directory:    string,
	documents:    map[string]Document,
	diagnostics:  map[string]Published,
	probes_warnings: bool,
	encoding:     text.Encoding,
	capabilities: lsp.Server_Capabilities,
	last_id:      i64,
	mutex:        sync.Mutex,
	arrived:      sync.Cond,
	inbox:        [dynamic]lsp.Message,
	is_closed:    bool,
	keeps_files:  bool,
	answered_at:  map[i64]time.Tick,
	raw:          [dynamic]Raw_Message,
	received:     virtual.Arena,
}

@(private = "file")
Raw_Message :: struct {
	body:    string,
	arrived: time.Tick,
}

Document :: struct {
	version: int,
	text:    string,
}

Options :: struct {
	features:               []request.Feature,
	services:               []service.Service,
	odin_root:              string,
	settings:               string,
	folder:                 string,
	worker_count:           int,
	position_encodings:     []string,
	watches_files:          bool,
	watches_disk:           bool,
	index_cache:            string,
	versions_edits:         bool,
	markup:                 []string,
	wants_flat_symbols:     bool,
	folds_characters:       bool,
	completion_items:       lsp.Completion_Item_Support,
	editor:                 string,
	eager_code_actions:     bool,
	resolves_no_commands:   bool,
	token_types:            []string,
	token_modifiers:        []string,
	wants_refreshes:        bool,
	more_folders:           []string,
	lacks_commands:         bool,
	lacks_literals:         bool,
	lacks_disabled_actions: bool,
	reader:                 machine.Reader,
	allocator:              runtime.Allocator,
}

@(rodata)
ALL_ENCODINGS := []string{"utf-8", "utf-16"}

@(rodata)
ALL_MARKUP := []string{lsp.MARKDOWN, lsp.PLAIN_TEXT}

@(rodata)
RESOLVED_LATER := []string{"edit", "command"}

@(rodata)
EDITS_RESOLVED_LATER := []string{"edit"}

@(rodata)
ALL_TOKEN_TYPES := []string{"namespace", "type", "class", "enum", "interface", "struct", "typeParameter", "parameter", "variable", "property", "enumMember", "event", "function", "method", "macro", "keyword", "modifier", "comment", "string", "number", "regexp", "operator", "decorator", "label"}

@(rodata)
ALL_TOKEN_MODIFIERS := []string{"declaration", "definition", "readonly", "static", "deprecated", "abstract", "async", "modification", "documentation", "defaultLibrary"}

@(rodata)
ALL_TAGS := []lsp.Diagnostic_Tag{.Unnecessary, .Deprecated}

default_options :: proc() -> Options {
	return {
		features = features.ALL,
		worker_count = 2,
		position_encodings = ALL_ENCODINGS,
		markup = ALL_MARKUP,
		token_types = ALL_TOKEN_TYPES,
		token_modifiers = ALL_TOKEN_MODIFIERS,
		allocator = runtime.heap_allocator(),
	}
}

create_client :: proc(t: ^testing.T, files: []Project_File, directory := "") -> ^Client {
	client := new(Client, runtime.heap_allocator())
	client.t = t
	error := virtual.arena_init_growing(&client.arena)
	fmt.assertf(error == nil, "could not create the client's arena: %v", error)
	client.allocator = virtual.arena_allocator(&client.arena)
	context.allocator = client.allocator
	client.documents = make(map[string]Document)
	client.diagnostics = make(map[string]Published)
	client.inbox = make([dynamic]lsp.Message)
	client.answered_at = make(map[i64]time.Tick)
	error = virtual.arena_init_growing(&client.received)
	fmt.assertf(error == nil, "could not create the arena of the client's messages: %v", error)
	client.raw = make([dynamic]Raw_Message, runtime.heap_allocator())
	client.keeps_files = directory != ""
	client.directory = strings.clone(directory) if client.keeps_files else create_directory(files)
	return client
}

connect_in_process :: proc(t: ^testing.T, files: []Project_File, options: Options, directory := "") -> ^Client {
	client := create_client(t, files, directory)
	if options.odin_root != "" && !client.keeps_files {
		configure_odin_root(client.directory, options.odin_root, options.settings)
	}
	server_options := server.Options {
		features     = options.features,
		services     = slice.clone(options.services, client.allocator),
		worker_count = options.worker_count,
		output       = {client, receive_body},
		reader       = options.reader,
		watches_disk = options.watches_disk,
		index_cache  = options.index_cache,
	}
	client.transport = {
		data = server.start(server_options, options.allocator),
		send = proc(data: rawptr, body: string) {
			server.post((^server.Server)(data), body)
		},
		close = proc(data: rawptr) -> (exit_code: int) {
			return server.finish((^server.Server)(data))
		},
	}
	return client
}

disconnect :: proc(client: ^Client) -> (exit_code: int) {
	exit_code = client.transport.close(client.transport.data)
	if !client.keeps_files {
		remove_directory(client.directory)
	}
	delete(client.raw)
	virtual.arena_destroy(&client.received)
	virtual.arena_destroy(&client.arena)
	free(client, runtime.heap_allocator())
	return
}

receive_body :: proc(data: rawptr, body: string) {
	arrived := time.tick_now()
	client := (^Client)(data)
	sync.guard(&client.mutex)
	kept := strings.clone(body, virtual.arena_allocator(&client.received))
	append(&client.raw, Raw_Message{kept, arrived})
	sync.broadcast(&client.arrived)
}

@(private = "file")
parse_received :: proc(client: ^Client) {
	allocator := virtual.arena_allocator(&client.received)
	for raw in client.raw {
		message, problem := lsp.parse_message(raw.body, allocator)
		fmt.assertf(problem == nil, "the server sent an invalid message (%v): %s", problem, raw.body)
		if id, is_numbered := message.id.(i64); is_numbered && message.kind == .Response {
			client.answered_at[id] = raw.arrived
		}
		append(&client.inbox, message)
	}
	clear(&client.raw)
}

forget_messages :: proc(client: ^Client) {
	sync.guard(&client.mutex)
	clear(&client.inbox)
	clear(&client.raw)
	clear(&client.answered_at)
	virtual.arena_free_all(&client.received)
}

mark_closed :: proc(client: ^Client) {
	sync.guard(&client.mutex)
	client.is_closed = true
	sync.broadcast(&client.arrived)
}

has_ended :: proc(client: ^Client) -> bool {
	sync.guard(&client.mutex)
	return client.is_closed
}

send_raw :: proc(client: ^Client, body: string) {
	client.transport.send(client.transport.data, body)
}

send_request :: proc(client: ^Client, method: string, params: any) -> (id: i64) {
	client.last_id += 1
	send_raw(client, lsp.encode_request(client.last_id, method, params, client.allocator))
	return client.last_id
}

notify :: proc(client: ^Client, method: string, params: any) {
	send_raw(client, lsp.encode_notification(method, params, client.allocator))
}

wait_for_answer :: proc(client: ^Client, id: lsp.Request_Id, timeout := ANSWER_TIMEOUT) -> (answer: lsp.Message, ok: bool) {
	return wait_for(client, {kind = .Response, id = id}, timeout)
}

wait_for_call :: proc(client: ^Client, kind: lsp.Message_Kind, method: string, timeout := ANSWER_TIMEOUT) -> (call: lsp.Message, ok: bool) {
	return wait_for(client, {kind = kind, method = method}, timeout)
}

request_result :: proc(client: ^Client, method: string, params: any, $T: typeid, loc := #caller_location, timeout := ANSWER_TIMEOUT) -> (result: T, ok: bool) {
	context.allocator = client.allocator
	id := send_request(client, method, params)
	answer, answered := wait_for_answer(client, id, timeout)
	if !answered {
		report(client.t, loc, "%s was not answered", method)
		return
	}
	if answer.error != "" {
		report(client.t, loc, "%s failed: %s", method, answer.error)
		return
	}
	if !lsp.decode(answer.result, &result) {
		report(client.t, loc, "%s answered something unexpected: %s", method, answer.result)
		return
	}
	return result, true
}

error_code_of :: proc(message: lsp.Message) -> lsp.Error_Code {
	failure: struct {
		code: lsp.Error_Code,
	}
	lsp.decode(message.error, &failure, context.temp_allocator)
	return failure.code
}

initialize :: proc(client: ^Client, options: Options, loc := #caller_location) -> bool {
	context.allocator = client.allocator
	folders := make([]lsp.Workspace_Folder, 1 + len(options.more_folders))
	folders[0] = {uri_in(client, options.folder), "test"}
	for folder, i in options.more_folders {
		folders[i + 1] = {uri_in(client, folder), folder}
	}
	params := lsp.Initialize_Params {
		root_uri          = folders[0].uri,
		workspace_folders = folders,
		client_info       = {options.editor},
	}
	params.capabilities.general.position_encodings = options.position_encodings
	if !options.lacks_commands {
		params.capabilities.workspace.execute_command = lsp.Dynamic_Registration{true}
	}
	if !options.lacks_literals {
		params.capabilities.text_document.code_action.literal_support = lsp.Code_Action_Literal_Support{}
	}
	params.capabilities.workspace.did_change_watched_files.dynamic_registration = options.watches_files
	params.capabilities.workspace.workspace_edit.document_changes = options.versions_edits
	params.capabilities.text_document.hover.content_format = options.markup
	params.capabilities.text_document.signature_help.signature_information.documentation_format = options.markup
	params.capabilities.text_document.signature_help.signature_information.active_parameter_support = true
	params.capabilities.text_document.code_action.disabled_support = !options.lacks_disabled_actions
	if !options.eager_code_actions {
		params.capabilities.text_document.code_action.data_support = true
		params.capabilities.text_document.code_action.resolve_support.properties = EDITS_RESOLVED_LATER if options.resolves_no_commands else RESOLVED_LATER
	}
	params.capabilities.text_document.completion.completion_item = options.completion_items
	params.capabilities.text_document.document_symbol.hierarchical = !options.wants_flat_symbols
	params.capabilities.text_document.folding_range.line_folding_only = !options.folds_characters
	params.capabilities.text_document.publish_diagnostics.related_information = true
	params.capabilities.text_document.publish_diagnostics.tag_support.value_set = ALL_TAGS
	full := make(json.Object)
	full["delta"] = json.Boolean(true)
	params.capabilities.text_document.semantic_tokens = {
		requests        = {range = json.Boolean(true), full = full},
		token_types     = options.token_types,
		token_modifiers = options.token_modifiers,
	}
	params.capabilities.workspace.semantic_tokens.refresh_support = options.wants_refreshes
	params.capabilities.workspace.inlay_hint.refresh_support = options.wants_refreshes
	result := request_result(client, "initialize", params, lsp.Initialize_Result, loc) or_return
	client.capabilities = result.capabilities
	client.encoding = .Utf8 if result.capabilities.position_encoding == "utf-8" else .Utf16
	notify(client, "initialized", struct {}{})
	return true
}

uri_in :: proc(client: ^Client, path: string) -> string {
	return workspace.uri_from_path(path_in(client.directory, path, context.temp_allocator), client.allocator)
}

@(private)
report :: proc(t: ^testing.T, loc: runtime.Source_Code_Location, format: string, arguments: ..any) {
	testing.expectf(t, false, format, ..arguments, loc = loc)
}

@(private = "file")
wait_for :: proc(client: ^Client, wanted: lsp.Message, timeout: time.Duration) -> (found: lsp.Message, ok: bool) {
	deadline := time.time_add(time.now(), timeout)
	sync.guard(&client.mutex)
	for {
		parse_received(client)
		for message, i in client.inbox {
			if message.kind == wanted.kind && message.method == wanted.method && (wanted.kind != .Response || message.id == wanted.id) {
				ordered_remove(&client.inbox, i)
				return message, true
			}
		}
		remaining := time.diff(time.now(), deadline)
		if client.is_closed || remaining <= 0 {
			return
		}
		sync.wait_with_timeout(&client.arrived, &client.mutex, remaining)
	}
}
