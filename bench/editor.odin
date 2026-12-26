package bench

import "../src/lsp"
import "../src/text"
import "../src/workspace"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

SCREEN_LINES :: 60

Editor :: struct {
	server:    ^Server,
	directory: string,
}

Document :: struct {
	editor:    ^Editor,
	uri:       string,
	buffer:    text.Buffer,
	version:   int,
	colouring: string,
}

@(rodata)
TOKEN_TYPES := []string{"namespace", "type", "class", "enum", "interface", "struct", "typeParameter", "parameter", "variable", "property", "enumMember", "event", "function", "method", "macro", "keyword", "modifier", "comment", "string", "number", "regexp", "operator", "decorator", "label"}

@(rodata)
TOKEN_MODIFIERS := []string{"declaration", "definition", "readonly", "static", "deprecated", "abstract", "async", "modification", "documentation", "defaultLibrary"}

start_editor :: proc(binary, pressure, directory: string) -> (editor: ^Editor) {
	editor = new(Editor)
	editor.directory = directory
	editor.server = start_server(binary, pressure)
	root := workspace.uri_from_path(directory, context.temp_allocator)
	params := lsp.Initialize_Params {
		root_uri          = root,
		workspace_folders = {{root, "ravenls"}},
		client_info       = {"Visual Studio Code"},
	}
	params.capabilities.general.position_encodings = {"utf-16"}
	in_workspace := &params.capabilities.workspace
	in_workspace.apply_edit = true
	in_workspace.execute_command = lsp.Dynamic_Registration{true}
	in_workspace.did_change_watched_files.dynamic_registration = true
	in_workspace.workspace_edit.document_changes = true
	in_workspace.semantic_tokens.refresh_support = true
	in_workspace.inlay_hint.refresh_support = true
	in_document := &params.capabilities.text_document
	in_document.code_action.data_support = true
	in_document.code_action.disabled_support = true
	in_document.code_action.resolve_support.properties = {"edit", "command"}
	in_document.code_action.literal_support = lsp.Code_Action_Literal_Support{}
	in_document.publish_diagnostics.related_information = true
	in_document.publish_diagnostics.tag_support.value_set = {.Unnecessary, .Deprecated}
	in_document.completion.completion_item = {
		snippets             = true,
		commit_characters    = true,
		deprecated           = true,
		label_details        = true,
		documentation_format = {lsp.MARKDOWN, lsp.PLAIN_TEXT},
	}
	in_document.hover.content_format = {lsp.MARKDOWN, lsp.PLAIN_TEXT}
	in_document.signature_help.signature_information.documentation_format = {lsp.MARKDOWN, lsp.PLAIN_TEXT}
	in_document.signature_help.signature_information.active_parameter_support = true
	in_document.document_symbol.hierarchical = true
	in_document.folding_range.line_folding_only = true
	full := make(json.Object, context.temp_allocator)
	full["delta"] = json.Boolean(true)
	in_document.semantic_tokens = {
		requests        = {range = json.Boolean(true), full = full},
		token_types     = TOKEN_TYPES,
		token_modifiers = TOKEN_MODIFIERS,
	}
	_, is_ready := wait_for_reply(editor.server, ask(editor.server, "initialize", params))
	fmt.assertf(is_ready, "%s did not start", binary)
	tell(editor.server, "initialized", struct {}{})
	return
}

close_editor :: proc(editor: ^Editor) {
	exit_code := stop_server(editor.server)
	fmt.assertf(exit_code == 0, "the server ended with exit code %d", exit_code)
	free(editor)
}

read_code :: proc(editor: ^Editor, path: string) -> string {
	full_path := path if os.is_absolute_path(path) else strings.concatenate({editor.directory, "/", path}, context.temp_allocator)
	code, error := os.read_entire_file(full_path, context.temp_allocator)
	fmt.assertf(error == nil, "could not read %s: %v", full_path, error)
	unix_code, _ := strings.replace_all(string(code), "\r\n", "\n", context.temp_allocator)
	return unix_code
}

open_document :: proc(editor: ^Editor, path: string) -> (document: ^Document) {
	code := read_code(editor, path)
	document = new(Document)
	document.editor = editor
	full_path := path if os.is_absolute_path(path) else strings.concatenate({editor.directory, "/", path}, context.temp_allocator)
	document.uri = workspace.uri_from_path(full_path, context.allocator)
	document.version = 1
	text.set_content(&document.buffer, code)
	tell(editor.server, "textDocument/didOpen", lsp.Did_Open_Params{{document.uri, "odin", 1, code}})
	return
}

close_document :: proc(document: ^Document) {
	tell(document.editor.server, "textDocument/didClose", lsp.Text_Document_Params{{document.uri}})
	text.destroy_buffer(&document.buffer)
	delete(document.uri)
	delete(document.colouring)
	free(document)
}

code_of :: proc(document: ^Document) -> string {
	return text.content(document.buffer)
}

offset_of :: proc(document: ^Document, place: Place) -> int {
	start := strings.index(code_of(document), place.code)
	fmt.assertf(start >= 0, "%s has no %q", place.path, place.code)
	return start + strings.index(place.code, place.name)
}

position_in :: proc(document: ^Document, offset: int) -> lsp.Position {
	return text.position_at(code_of(document), document.buffer.lines[:], offset, .Utf16)
}

replace :: proc(document: ^Document, start, end: int, inserted: string) {
	range := lsp.Range{position_in(document, start), position_in(document, end)}
	text.replace(&document.buffer, start, end, inserted)
	document.version += 1
	tell(document.editor.server, "textDocument/didChange", lsp.Did_Change_Params{{document.uri, document.version}, {{range, inserted}}})
}

ask_at :: proc(document: ^Document, method: string, offset: int) -> i64 {
	return ask(document.editor.server, method, lsp.Text_Document_Position_Params{{document.uri}, position_in(document, offset)})
}

ask_for_completion :: proc(document: ^Document, offset: int, kind: lsp.Completion_Trigger_Kind) -> i64 {
	params := lsp.Completion_Params {
		text_document = {document.uri},
		position      = position_in(document, offset),
	}
	params.ctx.trigger_kind = kind
	if kind == .Trigger_Character {
		params.ctx.trigger_character = code_of(document)[offset - 1:offset]
	}
	return ask(document.editor.server, "textDocument/completion", params)
}

ask_for_actions :: proc(document: ^Document, offset: int) -> i64 {
	position := position_in(document, offset)
	return ask(document.editor.server, "textDocument/codeAction", lsp.Code_Action_Params{text_document = {document.uri}, range = {position, position}})
}

ask_for_colours :: proc(document: ^Document) -> i64 {
	if document.colouring == "" {
		return ask(document.editor.server, "textDocument/semanticTokens/full", lsp.Text_Document_Params{{document.uri}})
	}
	return ask(document.editor.server, "textDocument/semanticTokens/full/delta", lsp.Semantic_Tokens_Delta_Params{{document.uri}, document.colouring})
}

ask_for_colours_on_screen :: proc(document: ^Document, offset: int) -> i64 {
	return ask(document.editor.server, "textDocument/semanticTokens/range", lsp.Semantic_Tokens_Range_Params{{document.uri}, screen_around(document, offset)})
}

remember_colours :: proc(document: ^Document, reply: Reply) {
	if id := text_after(reply.body, `"resultId":"`, '"'); id != "" {
		delete(document.colouring)
		document.colouring = strings.clone(id)
	}
}

ask_for_decorations :: proc(document: ^Document, offset: int) {
	server := document.editor.server
	in_document := lsp.Text_Document_Params{{document.uri}}
	ask(server, "textDocument/inlayHint", lsp.Inlay_Hint_Params{{document.uri}, screen_around(document, offset)})
	ask(server, "textDocument/documentSymbol", in_document)
	ask(server, "textDocument/foldingRange", in_document)
	ask(server, "textDocument/documentLink", in_document)
	ask_at(document, "textDocument/documentHighlight", offset)
}

wait_for_everything :: proc(server: ^Server) {
	for id in 1 ..= server.last_id {
		if reply := reply_so_far(server, id); reply.asked != {} && !reply.is_here {
			_, _ = wait_for_reply(server, id)
		}
	}
	forget_replies(server)
}

@(private = "file")
screen_around :: proc(document: ^Document, offset: int) -> lsp.Range {
	line := position_in(document, offset).line
	last := u32(len(document.buffer.lines) - 1)
	return {{line - min(line, SCREEN_LINES / 2), 0}, {min(last, line + SCREEN_LINES / 2), 0}}
}

text_after :: proc(body, before: string, end: byte) -> string {
	start := strings.index(body, before)
	if start < 0 {
		return ""
	}
	rest := body[start + len(before):]
	length := strings.index_byte(rest, end)
	return rest[:length] if length >= 0 else ""
}

is_filled :: proc(reply: Reply) -> bool {
	RESULT :: `"result":`
	start := strings.index(reply.body, RESULT)
	if start < 0 {
		return false
	}
	result := reply.body[start + len(RESULT):]
	return !strings.has_prefix(result, "null") && !strings.has_prefix(result, "[]")
}

is_answered :: proc(reply: Reply) -> bool {
	return strings.contains(reply.body[:min(len(reply.body), 60)], `"result":`)
}

elapsed_since :: proc(reply: Reply, start: time.Tick) -> time.Duration {
	return time.tick_diff(start, reply.arrived)
}
