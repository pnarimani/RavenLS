package readonly_pointers

import "../../lsp"
import "../../pointer_parameters"
import "../../refactor"
import "../../request"
import "../../usages"
import "core:fmt"

FEATURE := request.Feature {
	code_actions = {offer = offer, resolve = resolve, kinds = KINDS},
}

@(private = "file")
KINDS := []string{lsp.QUICK_FIX}

@(private = "file")
ACTION :: "pass_by_value"

@(private = "file")
offer :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	if !ctx.view.settings.warns_readonly_pointers || !request.is_code_action_wanted(lsp.QUICK_FIX, params.ctx.only) {
		return nil
	}
	start, end := request.offset_at(ctx, params.range.start), request.offset_at(ctx, params.range.end)
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	actions := make([dynamic]lsp.Code_Action)
	for finding in findings_at(&search, start, end) {
		title := title_of(finding)
		action := lsp.Code_Action {
			title       = title,
			kind        = lsp.QUICK_FIX,
			diagnostics = request.find_solved(ctx, params, finding.message, finding.start, finding.end),
		}
		if refactor.can_resolve_later(ctx.client) {
			action.data = refactor.data_of(ctx, ACTION, finding.start, finding.end)
			append(&actions, action)
			continue
		}
		change := new(pointer_parameters.Change)
		if !pointer_parameters.plan(change, &search, finding) || change.reason != "" {
			continue
		}
		action.edit = refactor.workspace_edit(ctx, &change.plan)
		append(&actions, action)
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
	for finding in findings_at(&search, data.start, data.end) {
		if finding.start != data.start || finding.end != data.end || title_of(finding) != action.title {
			continue
		}
		change := new(pointer_parameters.Change)
		if !pointer_parameters.plan(change, &search, finding) {
			return action
		}
		if change.reason != "" {
			request.fail(ctx, .Request_Failed, change.reason)
			return action
		}
		resolved := action
		resolved.edit = refactor.workspace_edit(ctx, &change.plan)
		return resolved
	}
	if !request.is_cancelled(ctx) && !ctx.needs_turn {
		request.fail(ctx, .Request_Failed, "this warning is no longer here")
	}
	return action
}

@(private = "file")
title_of :: proc(finding: pointer_parameters.Finding) -> string {
	return fmt.aprintf("Pass '%s' by value", finding.name)
}

@(private = "file")
findings_at :: proc(search: ^usages.Search, start, end: int) -> []pointer_parameters.Finding {
	touched := make([dynamic]pointer_parameters.Finding)
	for finding in pointer_parameters.find(search, search.ctx.file, start, end) {
		if finding.start <= end && start <= finding.end {
			append(&touched, finding)
		}
	}
	return touched[:]
}
