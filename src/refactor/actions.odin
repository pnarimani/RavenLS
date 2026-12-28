package refactor

import "../lsp"
import "../request"
import "../snapshot"
import "../syntax"
import "../text"
import "core:encoding/json"
import "core:slice"
import "core:strings"

@(private)
RENAME_COMMAND :: "ravenls.rename"

rename_command :: proc(uri: string, position: lsp.Position) -> lsp.Command {
	document := make(json.Object)
	document["uri"] = json.String(uri)
	place := make(json.Object)
	place["line"] = json.Integer(position.line)
	place["character"] = json.Integer(position.character)
	argument := make(json.Object)
	argument["textDocument"] = document
	argument["position"] = place
	arguments := make([]json.Value, 1)
	arguments[0] = argument
	return {"Rename", RENAME_COMMAND, arguments}
}

position_of_declared :: proc(plan: ^Plan, file: ^syntax.File, declared: Declared) -> (position: lsp.Position, ok: bool) {
	sort(plan)
	edits := plan.by_path[file.path]
	if edits == nil || !is_as_planned(plan, file) {
		return
	}
	added_lines := 0
	for edit in edits.edits {
		for declaring in edit.declares {
			if declaring.declared != declared {
				continue
			}
			start := text.position_at(file.text, file.lines, edit.start, plan.search.ctx.client.encoding)
			before := edit.text[:declaring.at]
			newline := strings.last_index_byte(before, '\n')
			character := int(start.character) + len(before) if newline < 0 else len(before) - newline - 1
			return {u32(int(start.line) + added_lines + strings.count(before, "\n")), u32(character)}, true
		}
		added_lines += strings.count(edit.text, "\n") - strings.count(file.text[edit.start:edit.end], "\n")
	}
	return
}

can_resolve_later :: proc(client: ^lsp.Client) -> bool {
	support := client.capabilities.text_document.code_action
	return support.data_support && slice.contains(support.resolve_support.properties, "edit")
}

append_disabled :: proc(ctx: ^request.Context, actions: ^[dynamic]lsp.Code_Action, title, kind, reason: string) {
	if ctx.client.capabilities.text_document.code_action.disabled_support {
		append(actions, lsp.Code_Action{title = title, kind = kind, disabled = lsp.Disabled_Reason{reason}})
	}
}

@(private)
Action_Data :: struct {
	action:     string,
	path:       string,
	version:    int,
	start, end: int,
}

data_of :: proc(ctx: ^request.Context, action: string, start, end: int) -> json.Value {
	object := make(json.Object)
	object["action"] = json.String(action)
	object["path"] = json.String(ctx.file.path)
	object["version"] = json.Integer(version_of(ctx, ctx.file.path))
	object["start"] = json.Integer(start)
	object["end"] = json.Integer(end)
	return object
}

read_data :: proc(ctx: ^request.Context, value: json.Value) -> (data: Action_Data, ok: bool) {
	object := value.(json.Object) or_return
	data.action = string(object["action"].(json.String) or_return)
	data.path = string(object["path"].(json.String) or_return)
	data.version = number(object["version"]) or_return
	data.start = number(object["start"]) or_return
	data.end = number(object["end"]) or_return
	file := request.file_at(ctx, data.path)
	if file == nil || version_of(ctx, data.path) != data.version || data.start < 0 || data.end > len(file.text) || data.start > data.end {
		return data, false
	}
	ctx.file = request.keep(ctx, file)
	return data, true
}

@(private = "file")
number :: proc(value: json.Value) -> (result: int, ok: bool) {
	#partial switch found in value {
	case json.Integer:
		return int(found), true
	case json.Float:
		return int(found), true
	}
	return
}

@(private = "file")
version_of :: proc(ctx: ^request.Context, path: string) -> int {
	if open := snapshot.find_open_file(ctx.view, path); open != nil {
		return open.version
	}
	return -1
}
