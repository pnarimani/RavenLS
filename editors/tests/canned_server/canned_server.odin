package canned_server

import "../../../src/lsp"
import "../../../src/request"
import "../../../src/server"
import "../../../src/service"
import "../../../src/syntax"
import "../../../src/text"
import "core:encoding/json"
import "core:os"
import "core:slice"
import "core:strings"

PLAYER :: "game/player.odin"
MAIN :: "main.odin"
HEAL :: "heal"
TO_UPPER :: "to_upper"
SIGNATURE :: "heal :: proc(amount: int)"
EXTRACTED :: "value"
COLLECTION_IMPORT :: "import \"kit:"
ADD_COLLECTION :: "ravenls.addCollection"

@(rodata)
TOKEN_TYPES := []string{"function"}

@(rodata)
TAGS := []lsp.Diagnostic_Tag{.Unnecessary}
CHECKED :: "if health <= 0 {\n\t\thealth = 1\n\t}\n"
INVERTED :: "if health > 0 {\n\t\treturn\n\t}\n\thealth = 1\n"

PARAMETER :: "bonus"

FEATURES := []request.Feature {
	{
		methods = {
			request.method("textDocument/hover", hover),
			request.method("textDocument/definition", definition),
			request.method("textDocument/references", references),
			request.method("textDocument/prepareRename", prepare_rename),
			request.method("textDocument/rename", rename),
			request.method("textDocument/formatting", format),
			request.method("textDocument/rangeFormatting", format_range),
			request.method("workspace/symbol", find_symbol),
			request.method("textDocument/semanticTokens/full", colour_heal),
			request.method("textDocument/inlayHint", hint_argument),
		},
		completion = {complete = complete, trigger_characters = {"."}},
		code_actions = {offer = offer_actions, kinds = {lsp.QUICK_FIX, lsp.REFACTOR_EXTRACT, lsp.REFACTOR_REWRITE}},
		commands = {request.command(ADD_COLLECTION, add_collection)},
		advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
			capabilities.hover_provider = true
			capabilities.definition_provider = true
			capabilities.references_provider = true
			capabilities.formatting_provider = true
			capabilities.range_formatting_provider = true
			capabilities.workspace_symbol_provider = true
			capabilities.rename_provider = lsp.Rename_Options{true}
			capabilities.inlay_hint_provider = true
			capabilities.semantic_tokens_provider = lsp.Semantic_Tokens_Options {
				legend = {token_types = TOKEN_TYPES, token_modifiers = {}},
				full   = lsp.Semantic_Tokens_Full{},
			}
		},
	},
	{code_actions = {offer = invert_check, kinds = {lsp.REFACTOR_REWRITE}}},
}

SERVICES := []service.Service {
	{
		name = "canned diagnostics",
		start = proc(host: ^service.Host) -> rawptr {
			return host
		},
		document_changed = report_errors,
		stop = proc(_: rawptr) {},
	},
}

main :: proc() {
	os.exit(server.run_stdio(FEATURES, SERVICES))
}

report_errors :: proc(data: rawptr, owner: ^service.Owner, file: ^syntax.File) {
	diagnostics: [3]lsp.Diagnostic
	count := 0
	if extra := strings.index(file.text, "(5("); extra >= 0 {
		diagnostics[0] = {
			range    = text.range_at(file.text, file.lines, extra + 2, extra + 3, .Utf16),
			severity = .Error,
			message  = "expected ')'",
		}
		count = 1
	}
	if start := strings.index(file.text, "when false {"); start >= 0 {
		diagnostics[count] = {
			range    = text.range_at(file.text, file.lines, start, start + len("when false {"), .Utf16),
			severity = .Hint,
			message  = "not compiled for this target",
			tags     = TAGS,
		}
		count += 1
	}
	if start := strings.index(file.text, COLLECTION_IMPORT); start >= 0 && !has_collection(owner, "kit") {
		length := strings.index_byte(file.text[start:], '\n')
		diagnostics[count] = {
			range    = text.range_at(file.text, file.lines, start, start + length, .Utf16),
			severity = .Error,
			message  = "Unknown library collection: 'kit'",
		}
		count += 1
	}
	service.notify((^service.Host)(data), "textDocument/publishDiagnostics", lsp.Publish_Diagnostics_Params{uri = file.uri, diagnostics = diagnostics[:count]})
}

has_collection :: proc(owner: ^service.Owner, name: string) -> bool {
	for collection in service.current_view(owner).settings.collections {
		if collection.name == name {
			return true
		}
	}
	return false
}

colour_heal :: proc(ctx: ^request.Context, _: lsp.Text_Document_Params) -> (tokens: lsp.Semantic_Tokens) {
	data := make([dynamic]u32)
	previous: lsp.Position
	for start in places_of(ctx.file.text, HEAL) {
		position := request.range_of(ctx, ctx.file, start, start).start
		column := position.character - (previous.character if position.line == previous.line else 0)
		append(&data, u32(position.line - previous.line), u32(column), u32(len(HEAL)), 0, 0)
		previous = position
	}
	tokens.data = data[:]
	return
}

hint_argument :: proc(ctx: ^request.Context, _: Range_Params) -> []lsp.Inlay_Hint {
	places := places_of(ctx.file.text, "spread")
	if len(places) == 0 {
		return {}
	}
	hints := make([]lsp.Inlay_Hint, 1)
	label := make([]lsp.Inlay_Hint_Label_Part, 1)
	label[0] = {value = "low:"}
	end := places[len(places) - 1] + len("spread(")
	hints[0] = {position = request.range_of(ctx, ctx.file, end, end).start, label = label, kind = .Parameter}
	return hints
}

hover :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> Maybe(lsp.Hover) {
	word := word_at(ctx, params.position)
	return lsp.Hover{contents = {lsp.MARKDOWN, SIGNATURE}} if word.text == HEAL else nil
}

definition :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> Maybe(lsp.Location) {
	if word_at(ctx, params.position).text != HEAL {
		return nil
	}
	return signature_in_player(ctx)
}

signature_in_player :: proc(ctx: ^request.Context) -> lsp.Location {
	file := project_file(ctx, PLAYER)
	start := strings.index(file.text, SIGNATURE)
	return request.location_of(ctx, file, start, start + len(HEAL))
}

prepare_rename :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> Maybe(lsp.Range) {
	word := word_at(ctx, params.position)
	return request.range_of(ctx, ctx.file, word.start, word.start + len(word.text)) if word.text != "" else nil
}

references :: proc(ctx: ^request.Context, params: lsp.Reference_Params) -> []lsp.Location {
	name := word_at(ctx, params.position).text
	locations := make([dynamic]lsp.Location)
	for path in ([]string{MAIN, PLAYER}) {
		file := project_file(ctx, path)
		for start in places_of(file.text, name) {
			append(&locations, request.location_of(ctx, file, start, start + len(name)))
		}
	}
	return locations[:]
}

rename :: proc(ctx: ^request.Context, params: lsp.Rename_Params) -> lsp.Workspace_Edit {
	old_name := word_at(ctx, params.position).text
	changes := make(map[string][]lsp.Text_Edit)
	for name in ([]string{MAIN, PLAYER}) {
		file := project_file(ctx, name)
		edits := make([dynamic]lsp.Text_Edit)
		for start in places_of(file.text, old_name) {
			append(&edits, lsp.Text_Edit{request.range_of(ctx, file, start, start + len(old_name)), params.new_name})
		}
		changes[file.uri] = edits[:]
	}
	return {changes = changes}
}

places_of :: proc(code, name: string) -> []int {
	places := make([dynamic]int)
	for start in 0 ..< len(code) {
		if word := word_around(code, start); word.start == start && word.text == name {
			append(&places, start)
		}
	}
	return places[:]
}

format :: proc(ctx: ^request.Context, _: lsp.Text_Document_Params) -> []lsp.Text_Edit {
	return remove_extra_spaces(ctx, 0, len(ctx.file.text))
}

Range_Params :: struct {
	text_document: lsp.Text_Document_Identifier `json:"textDocument"`,
	range:         lsp.Range,
}

format_range :: proc(ctx: ^request.Context, params: Range_Params) -> []lsp.Text_Edit {
	return remove_extra_spaces(ctx, request.offset_at(ctx, params.range.start), request.offset_at(ctx, params.range.end))
}

remove_extra_spaces :: proc(ctx: ^request.Context, from, to: int) -> []lsp.Text_Edit {
	edits := make([dynamic]lsp.Text_Edit)
	for start := from; start < to; start += 1 {
		end := start
		for end < to && ctx.file.text[end] == ' ' {
			end += 1
		}
		if end - start > 1 {
			append(&edits, lsp.Text_Edit{request.range_of(ctx, ctx.file, start, end), " "})
			start = end
		}
	}
	return edits[:]
}

find_symbol :: proc(ctx: ^request.Context, params: lsp.Workspace_Symbol_Params) -> []lsp.Workspace_Symbol {
	if params.query != HEAL {
		return nil
	}
	symbols := make([]lsp.Workspace_Symbol, 1)
	symbols[0] = {name = HEAL, kind = .Function, location = signature_in_player(ctx)}
	return symbols
}

complete :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> (list: lsp.Completion_List) {
	if strings.has_prefix(HEAL, word_at(ctx, params.position).text) {
		list.items = make([]lsp.Completion_Item, 1)
		list.items[0] = {label = HEAL, kind = .Function, detail = SIGNATURE}
	} else if strings.has_prefix(TO_UPPER, word_at(ctx, params.position).text) {
		list.items = make([]lsp.Completion_Item, 1)
		list.items[0] = {label = TO_UPPER, kind = .Function}
	}
	return
}

offer_actions :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	start := request.offset_at(ctx, params.range.start)
	line := strings.last_index_byte(ctx.file.text[:start], '\n') + 1
	if !strings.has_prefix(ctx.file.text[line:], COLLECTION_IMPORT) {
		return offer_refactorings(ctx, params)
	}
	encoded, _ := json.marshal(params.text_document)
	arguments := make([]json.Value, 1)
	arguments[0], _ = json.parse(encoded)
	actions := make([]lsp.Code_Action, 1)
	actions[0] = {
		title   = `Add collection "kit": "libs/kit"`,
		kind    = lsp.QUICK_FIX,
		command = lsp.Command{"Add collection", ADD_COLLECTION, arguments},
	}
	return actions
}

add_collection :: proc(ctx: ^request.Context, document: lsp.Text_Document_Identifier) -> Maybe(bool) {
	path, _ := os.join_path({ctx.view.settings.roots[0], "ravenls.json5"}, context.temp_allocator)
	if os.write_entire_file(path, "{\"collections\": {\"kit\": \"libs/kit\"}}\n") != nil {
		return false
	}
	request.report_change(ctx, path)
	request.notify(ctx, "textDocument/publishDiagnostics", lsp.Publish_Diagnostics_Params{uri = document.uri, diagnostics = {}})
	return true
}

offer_refactorings :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	start := request.offset_at(ctx, params.range.start)
	end := request.offset_at(ctx, params.range.end)
	actions := make([dynamic]lsp.Code_Action)
	if start == end {
		if word := word_at(ctx, params.range.start); word.text == PARAMETER {
			declared := word.start + len(PARAMETER) + len(": int")
			append(&actions, lsp.Code_Action{title = "Delete parameter", kind = lsp.REFACTOR_REWRITE, edit = edit_of(ctx, {request.range_of(ctx, ctx.file, word.start, declared), ""})})
		}
		return actions[:]
	}
	line_start := strings.last_index_byte(ctx.file.text[:start], '\n') + 1
	declaration := strings.concatenate({"\t", EXTRACTED, " := ", ctx.file.text[start:end], "\n"})
	replaced := lsp.Text_Edit{request.range_of(ctx, ctx.file, start, end), EXTRACTED}
	declared_at := request.range_of(ctx, ctx.file, line_start, line_start).start
	declared_at.character += 1
	append(&actions, lsp.Code_Action {
		title   = "Extract variable",
		kind    = lsp.REFACTOR_EXTRACT,
		edit    = edit_of(ctx, {request.range_of(ctx, ctx.file, line_start, line_start), declaration}, replaced),
		command = rename_at(params.text_document, declared_at),
	})
	append(&actions, lsp.Code_Action {
		title   = "Extract parameter",
		kind    = lsp.REFACTOR_EXTRACT,
		edit    = edit_of(ctx, replaced),
		command = rename_at(params.text_document, replaced.range.start),
	})
	return actions[:]
}

edit_of :: proc(ctx: ^request.Context, edits: ..lsp.Text_Edit) -> lsp.Workspace_Edit {
	changes := make(map[string][]lsp.Text_Edit)
	changes[ctx.file.uri] = slice.clone(edits)
	return {changes = changes}
}

rename_at :: proc(document: lsp.Text_Document_Identifier, position: lsp.Position) -> lsp.Command {
	encoded, _ := json.marshal(lsp.Text_Document_Position_Params{document, position})
	arguments := make([]json.Value, 1)
	arguments[0], _ = json.parse(encoded)
	return {"Rename", "ravenls.rename", arguments}
}

invert_check :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	start := strings.index(ctx.file.text, CHECKED)
	offset := request.offset_at(ctx, params.range.start)
	if start < 0 || offset < start || offset >= start + len(CHECKED) {
		return nil
	}
	edits := make([]lsp.Text_Edit, 1)
	edits[0] = {request.range_of(ctx, ctx.file, start, start + len(CHECKED)), INVERTED}
	changes := make(map[string][]lsp.Text_Edit)
	changes[ctx.file.uri] = edits
	actions := make([]lsp.Code_Action, 1)
	actions[0] = {title = "Invert if", kind = lsp.REFACTOR_REWRITE, edit = lsp.Workspace_Edit{changes = changes}}
	return actions
}

Word :: struct {
	text:  string,
	start: int,
}

word_at :: proc(ctx: ^request.Context, position: lsp.Position) -> Word {
	return word_around(ctx.file.text, request.offset_at(ctx, position))
}

word_around :: proc(source: string, offset: int) -> Word {
	is_part :: proc(character: u8) -> bool {
		return character == '_' || character >= 'a' && character <= 'z' || character >= 'A' && character <= 'Z'
	}
	start, end := offset, offset
	for start > 0 && is_part(source[start - 1]) {
		start -= 1
	}
	for end < len(source) && is_part(source[end]) {
		end += 1
	}
	return {source[start:end], start}
}

project_file :: proc(ctx: ^request.Context, name: string) -> ^syntax.File {
	path, _ := os.join_path({ctx.view.settings.roots[0], name}, context.temp_allocator)
	return request.file_at(ctx, path)
}
