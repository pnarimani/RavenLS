package imports

import "../../index"
import "../../lsp"
import "../../request"
import "../../syntax"
import "core:strings"

FEATURE := request.Feature {
	code_actions = {offer = offer_actions, kinds = KINDS},
}

@(private)
KINDS := []string{lsp.QUICK_FIX, lsp.SOURCE_ORGANIZE_IMPORTS, lsp.SOURCE_REMOVE_UNUSED_IMPORTS}

@(private)
offer_actions :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	actions := make([dynamic]lsp.Code_Action)
	only := params.ctx.only
	wants_fixes := request.is_code_action_wanted(lsp.QUICK_FIX, only)
	wants_removal := request.is_code_action_wanted(lsp.SOURCE_REMOVE_UNUSED_IMPORTS, only)
	wants_order := request.is_code_action_wanted(lsp.SOURCE_ORGANIZE_IMPORTS, only)
	if !wants_fixes && !wants_removal && !wants_order {
		return nil
	}
	imported := syntax.list_imports(ctx.file)
	if wants_order {
		add_action(ctx, &actions, "Organize imports", lsp.SOURCE_ORGANIZE_IMPORTS, organize(ctx, imported))
	}
	if !wants_fixes && !wants_removal || request.is_cancelled(ctx) {
		return actions[:]
	}
	unused := find_unused(ctx, imported)
	if wants_removal {
		add_action(ctx, &actions, "Remove unused imports", lsp.SOURCE_REMOVE_UNUSED_IMPORTS, remove(ctx, unused))
	}
	if wants_fixes {
		first, last := offset_of(ctx, params.range.start), offset_of(ctx, params.range.end)
		for candidate, i in unused {
			if candidate.start <= last && first <= candidate.end {
				title := strings.concatenate({"Remove unused import \"", candidate.path, "\""})
				add_action(ctx, &actions, title, lsp.QUICK_FIX, remove(ctx, unused[i:i + 1]))
			}
		}
	}
	return actions[:]
}

@(private)
offset_of :: proc(ctx: ^request.Context, position: lsp.Position) -> int {
	return request.offset_at(ctx, position)
}

@(private)
add_action :: proc(ctx: ^request.Context, actions: ^[dynamic]lsp.Code_Action, title, kind: string, edits: []lsp.Text_Edit) {
	if len(edits) == 0 {
		return
	}
	edit: lsp.Workspace_Edit
	edit.changes = make(map[string][]lsp.Text_Edit)
	edit.changes[ctx.file.uri] = edits
	append(actions, lsp.Code_Action{title = title, kind = kind, edit = edit})
}

@(private)
name_of :: proc(imported: syntax.Import) -> string {
	if imported.alias != "" {
		return imported.alias
	}
	return index.import_name_of("", imported.path)
}

@(private)
has_errors_before :: proc(file: ^syntax.File, offset: int) -> bool {
	for error in syntax.errors(file) {
		if error.offset <= offset {
			return true
		}
	}
	return false
}

@(private)
newline_of :: proc(file: ^syntax.File) -> string {
	first := strings.index_byte(file.text, '\n')
	return "\r\n" if first > 0 && file.text[first - 1] == '\r' else "\n"
}
