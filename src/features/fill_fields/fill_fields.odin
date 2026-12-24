package fill_fields

import "../../lsp"
import "../../refactor"
import "../../request"
import "../../usages"

FEATURE := request.Feature {
	code_actions = {offer = offer, resolve = resolve, kinds = KINDS},
}

@(private = "file")
KINDS := []string{lsp.REFACTOR_REWRITE}

@(private = "file")
TITLE :: "Fill missing struct fields"

@(private = "file")
ACTION :: "fill_fields"

@(private = "file")
offer :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	if !request.is_code_action_wanted(lsp.REFACTOR_REWRITE, params.ctx.only) {
		return nil
	}
	offset := request.offset_at(ctx, params.range.start)
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	target, is_found := literal_to_fill(usages.session_for(&search, ctx.file), ctx.file, offset)
	if !is_found {
		return nil
	}
	actions := make([dynamic]lsp.Code_Action)
	action := lsp.Code_Action {
		title = TITLE,
		kind  = lsp.REFACTOR_REWRITE,
	}
	if refactor.can_resolve_later(ctx.client) {
		action.data = refactor.data_of(ctx, ACTION, offset, offset)
		append(&actions, action)
		return actions[:]
	}
	plan: refactor.Plan
	refactor.begin(&plan, &search)
	plan_fill(&plan, target)
	if plan.reason == "" {
		refactor.check_written(&plan, target.session, ctx.file)
	}
	if plan.reason != "" {
		refactor.append_disabled(ctx, &actions, TITLE, lsp.REFACTOR_REWRITE, plan.reason)
		return actions[:]
	}
	action.edit = refactor.workspace_edit(ctx, &plan)
	append(&actions, action)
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
	target, is_found := literal_to_fill(usages.session_for(&search, ctx.file), ctx.file, data.start)
	if !is_found {
		if !request.is_cancelled(ctx) {
			request.fail(ctx, .Request_Failed, "there are no fields to fill here any more")
		}
		return action
	}
	plan: refactor.Plan
	refactor.begin(&plan, &search)
	plan_fill(&plan, target)
	if plan.reason == "" {
		refactor.check_written(&plan, target.session, ctx.file)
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
