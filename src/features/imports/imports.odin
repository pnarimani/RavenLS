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
	if wants_fixes {
		offer_missing(ctx, &actions, params, imported)
	}
	if wants_order {
		add_action(ctx, &actions, "Organize imports", lsp.SOURCE_ORGANIZE_IMPORTS, organize(ctx, imported))
	}
	if !wants_fixes && !wants_removal || request.is_cancelled(ctx) {
		return actions[:]
	}
	unused := find_unused(ctx, imported)
	if wants_removal {
		add_action(ctx, &actions, "Remove unused imports", lsp.SOURCE_REMOVE_UNUSED_IMPORTS, remove(ctx, imported, unused))
	}
	if wants_fixes {
		first, last := offset_of(ctx, params.range.start), offset_of(ctx, params.range.end)
		for candidate, i in unused {
			if candidate.start <= last && first <= candidate.end {
				title := strings.concatenate({"Remove unused import \"", candidate.path, "\""})
				problem := strings.concatenate({"'", name_of(candidate), "' declared but not used"}, context.temp_allocator)
				solved := find_solved(ctx, params, problem, candidate.start, candidate.end)
				add_action(ctx, &actions, title, lsp.QUICK_FIX, remove(ctx, imported, unused[i:i + 1]), solved, is_preferred = true)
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
add_action :: proc(ctx: ^request.Context, actions: ^[dynamic]lsp.Code_Action, title, kind: string, edits: []lsp.Text_Edit, solved: []lsp.Diagnostic = nil, is_preferred := false) {
	if len(edits) == 0 {
		return
	}
	edit: lsp.Workspace_Edit
	edit.changes = make(map[string][]lsp.Text_Edit)
	edit.changes[ctx.file.uri] = edits
	append(actions, lsp.Code_Action{title = title, kind = kind, diagnostics = solved, is_preferred = is_preferred, edit = edit})
}

@(private)
find_solved :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params, problem: string, start, end: int) -> []lsp.Diagnostic {
	solved := make([dynamic]lsp.Diagnostic)
	for diagnostic in params.ctx.diagnostics {
		place := strings.index(diagnostic.message, problem)
		if place < 0 || continues_word(diagnostic.message[place + len(problem):]) {
			continue
		}
		if offset_of(ctx, diagnostic.range.start) <= end && start <= offset_of(ctx, diagnostic.range.end) {
			append(&solved, diagnostic)
		}
	}
	return solved[:]
}

@(private)
continues_word :: proc(rest: string) -> bool {
	if rest == "" {
		return false
	}
	switch rest[0] {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', 0x80 ..= 0xff:
		return true
	}
	return false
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
