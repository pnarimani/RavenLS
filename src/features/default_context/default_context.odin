package default_context

import "../../lsp"
import "../../refactor"
import "../../request"
import "../../sema"
import "core:strings"

FEATURE := request.Feature {
	code_actions = {offer = offer, kinds = KINDS},
}

@(private = "file")
KINDS := []string{lsp.QUICK_FIX}

@(private = "file")
PROBLEM :: "'context' has not been defined within this scope"

@(private = "file")
offer :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	if !request.is_code_action_wanted(lsp.QUICK_FIX, params.ctx.only) {
		return nil
	}
	start, end := request.offset_at(ctx, params.range.start), request.offset_at(ctx, params.range.end)
	found, is_inside := sema.without_context_at(&ctx.resolver, ctx.file, start)
	if !is_inside || !found.needs_context && len(request.find_solved(ctx, params, PROBLEM, start, end)) == 0 {
		return nil
	}
	runtime := find_runtime(ctx)
	title := strings.concatenate({"Add '", statement_of(runtime.name), "'"})
	actions := make([dynamic]lsp.Code_Action)
	if is_hidden(ctx, found, runtime) {
		reason := strings.concatenate({"'", runtime.name, "' means something else here"})
		refactor.append_disabled(ctx, &actions, title, lsp.QUICK_FIX, reason)
		return actions[:]
	}
	edits := make([dynamic]lsp.Text_Edit)
	if runtime.is_missing {
		edit, is_possible := request.add_import(ctx, ctx.file, runtime.path, runtime.alias)
		if !is_possible {
			return nil
		}
		append(&edits, edit)
	}
	insert_statement(ctx, found, statement_of(runtime.name), &edits)
	changes := make(map[string][]lsp.Text_Edit)
	changes[ctx.file.uri] = edits[:]
	append(&actions, lsp.Code_Action {
		title        = title,
		kind         = lsp.QUICK_FIX,
		is_preferred = true,
		diagnostics  = request.find_solved(ctx, params, PROBLEM, found.body.pos.offset, found.body.end.offset),
		edit         = lsp.Workspace_Edit{changes = changes},
	})
	return actions[:]
}

@(private = "file")
statement_of :: proc(name: string) -> string {
	return strings.concatenate({"context = ", name, "." if name != "" else "", "default_context()"})
}
