package variables

import "../../lsp"
import "../../refactor"
import "../../request"
import "../../usages"

FEATURE := request.Feature {
	code_actions = {offer = offer, resolve = resolve, kinds = KINDS},
}

@(private = "file")
KINDS := []string{lsp.REFACTOR_EXTRACT, lsp.REFACTOR_INLINE}

@(private)
EXTRACT :: "extract"

@(private)
EXTRACT_ALL :: "extract_all"

@(private)
INLINE :: "inline"

@(private = "file")
offer :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	wants_extract := request.is_code_action_wanted(lsp.REFACTOR_EXTRACT, params.ctx.only)
	wants_inline := request.is_code_action_wanted(lsp.REFACTOR_INLINE, params.ctx.only)
	if !wants_extract && !wants_inline {
		return nil
	}
	start, end := request.offset_at(ctx, params.range.start), request.offset_at(ctx, params.range.end)
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	actions := make([dynamic]lsp.Code_Action)
	if wants_extract {
		offer_extract(ctx, &search, start, end, &actions)
	}
	if wants_inline {
		offer_inline(ctx, &search, start, end, &actions)
	}
	return actions[:]
}

@(private = "file")
resolve :: proc(ctx: ^request.Context, action: lsp.Code_Action) -> lsp.Code_Action {
	data, is_current := refactor.read_data(ctx, action.data)
	if !is_current {
		request.fail(ctx, .Content_Modified, "the file changed since this action was offered")
		return action
	}
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	plan: refactor.Plan
	refactor.begin(&plan, &search)
	switch data.action {
	case EXTRACT, EXTRACT_ALL:
		plan_extraction(&plan, data.start, data.end, data.action == EXTRACT_ALL)
	case INLINE:
		plan_inlining(&plan, data.start, data.end)
	}
	if plan.reason == "" {
		refactor.check(&plan)
	}
	if request.is_cancelled(ctx) {
		return action
	}
	if plan.reason != "" {
		request.fail(ctx, .Request_Failed, plan.reason)
		return action
	}
	resolved := action
	resolved.edit = refactor.workspace_edit(ctx, &plan)
	return resolved
}

@(private)
finish_action :: proc(plan: ^refactor.Plan, action: ^lsp.Code_Action, data: string, start, end: int) {
	ctx := plan.search.ctx
	if refactor.can_resolve_later(ctx.client) {
		action.data = refactor.data_of(ctx, data, start, end)
		return
	}
	refactor.check(plan)
	if plan.reason != "" {
		action.disabled = lsp.Disabled_Reason{plan.reason}
		action.command = nil
		return
	}
	action.edit = refactor.workspace_edit(ctx, plan)
}

@(private)
append_action :: proc(plan: ^refactor.Plan, actions: ^[dynamic]lsp.Code_Action, action: lsp.Code_Action) {
	if _, is_disabled := action.disabled.?; is_disabled && !plan.search.ctx.client.capabilities.text_document.code_action.disabled_support {
		return
	}
	append(actions, action)
}
