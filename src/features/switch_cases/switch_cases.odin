package switch_cases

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
FILL_TITLE :: "Fill missing switch cases"

@(private = "file")
FILL_ACTION :: "fill_cases"

@(private = "file")
PARTIAL_TITLE :: "Add #partial to switch"

@(private = "file")
PARTIAL_ACTION :: "add_partial"

@(private = "file")
offer :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	if !request.is_code_action_wanted(lsp.REFACTOR_REWRITE, params.ctx.only) {
		return nil
	}
	offset := request.offset_at(ctx, params.range.start)
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	target, is_found := switch_to_complete(usages.session_for(&search, ctx.file), ctx.file, offset)
	if !is_found {
		return nil
	}
	actions := make([dynamic]lsp.Code_Action)
	if refactor.can_resolve_later(ctx.client) {
		append(&actions, lsp.Code_Action{title = FILL_TITLE, kind = lsp.REFACTOR_REWRITE, data = refactor.data_of(ctx, FILL_ACTION, offset, offset)})
		if !target.is_partial {
			append(&actions, lsp.Code_Action{title = PARTIAL_TITLE, kind = lsp.REFACTOR_REWRITE, data = refactor.data_of(ctx, PARTIAL_ACTION, offset, offset)})
		}
		return actions[:]
	}
	append_planned(ctx, &actions, &search, &target, FILL_TITLE, FILL_ACTION)
	if !target.is_partial {
		append_planned(ctx, &actions, &search, &target, PARTIAL_TITLE, PARTIAL_ACTION)
	}
	return actions[:]
}

@(private = "file")
append_planned :: proc(ctx: ^request.Context, actions: ^[dynamic]lsp.Code_Action, search: ^usages.Search, target: ^Target, title, name: string) {
	plan: refactor.Plan
	refactor.begin(&plan, search)
	plan_action(&plan, target, name)
	if plan.reason != "" {
		refactor.append_disabled(ctx, actions, title, lsp.REFACTOR_REWRITE, plan.reason)
		return
	}
	append(actions, lsp.Code_Action{title = title, kind = lsp.REFACTOR_REWRITE, edit = refactor.workspace_edit(ctx, &plan)})
}

@(private = "file")
plan_action :: proc(plan: ^refactor.Plan, target: ^Target, name: string) {
	switch name {
	case FILL_ACTION:
		plan_fill(plan, target)
		if plan.reason == "" {
			refactor.check_written(plan, target.session, target.file)
		}
	case PARTIAL_ACTION:
		plan_partial(plan, target)
	}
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
	target, is_found := switch_to_complete(usages.session_for(&search, ctx.file), ctx.file, data.start)
	if !is_found {
		if !request.is_cancelled(ctx) {
			request.fail(ctx, .Request_Failed, "this switch has no missing cases any more")
		}
		return action
	}
	plan: refactor.Plan
	refactor.begin(&plan, &search)
	plan_action(&plan, &target, data.action)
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
