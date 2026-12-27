package coroutine_fixes

import "../../coroutines"
import "../../lsp"
import "../../refactor"
import "../../request"
import "../../sema"
import "../../syntax"
import "../../usages"

FEATURE := request.Feature {
	code_actions = {offer = offer, resolve = resolve, kinds = KINDS},
}

@(private = "file")
KINDS := []string{lsp.QUICK_FIX}

@(private = "file")
ACTION :: "fix_coroutine"

@(private)
Fix :: struct {
	using plan: refactor.Plan,
	session:    ^sema.Session,
	file:       ^syntax.File,
	found:      ^refactor.Scan,
	reach:      coroutines.Reach,
	finding:    coroutines.Finding,
	title:      string,
	library:    string,
}

@(private = "file")
offer :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	if !request.is_code_action_wanted(lsp.QUICK_FIX, params.ctx.only) || !shows_fixable_warning(params) {
		return nil
	}
	start, end := request.offset_at(ctx, params.range.start), request.offset_at(ctx, params.range.end)
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	reach := coroutines.reach_of(ctx.view.index)
	actions := make([dynamic]lsp.Code_Action)
	for finding in findings_at(&search, reach, start, end) {
		fix := new(Fix)
		if !plan_fix(fix, &search, reach, finding) {
			continue
		}
		action := lsp.Code_Action {
			title        = fix.title,
			kind         = lsp.QUICK_FIX,
			is_preferred = true,
			diagnostics  = request.find_solved(ctx, params, finding.message, finding.start, finding.end),
		}
		if refactor.can_resolve_later(ctx.client) {
			action.data = refactor.data_of(ctx, ACTION, finding.start, finding.end)
			append(&actions, action)
			continue
		}
		check_fix(fix)
		if fix.reason != "" {
			refactor.append_disabled(ctx, &actions, fix.title, lsp.QUICK_FIX, fix.reason)
			continue
		}
		action.edit = refactor.workspace_edit(ctx, &fix.plan)
		append(&actions, action)
	}
	return actions[:]
}

@(private = "file")
shows_fixable_warning :: proc(params: lsp.Code_Action_Params) -> bool {
	for diagnostic in params.ctx.diagnostics {
		if coroutines.is_fixable(diagnostic.message) {
			return true
		}
	}
	return false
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
	reach := coroutines.reach_of(ctx.view.index)
	for finding in findings_at(&search, reach, data.start, data.end) {
		fix := new(Fix)
		if finding.start != data.start || finding.end != data.end || !plan_fix(fix, &search, reach, finding) || fix.title != action.title {
			continue
		}
		check_fix(fix)
		if request.is_cancelled(ctx) {
			return action
		}
		if fix.reason != "" {
			request.fail(ctx, .Request_Failed, fix.reason)
			return action
		}
		resolved := action
		resolved.edit = refactor.workspace_edit(ctx, &fix.plan)
		return resolved
	}
	if !request.is_cancelled(ctx) {
		request.fail(ctx, .Request_Failed, "this mistake is no longer here")
	}
	return action
}

@(private = "file")
findings_at :: proc(search: ^usages.Search, reach: coroutines.Reach, start, end: int) -> []coroutines.Finding {
	ctx := search.ctx
	if len(reach.libraries) == 0 || !ctx.view.settings.warns_about_coroutines {
		return nil
	}
	touched := make([dynamic]coroutines.Finding)
	for finding in coroutines.find(usages.session_for(search, ctx.file), ctx.file, reach, start, end) {
		if finding.start <= end && start <= finding.end {
			append(&touched, finding)
		}
	}
	return touched[:]
}

@(private = "file")
plan_fix :: proc(fix: ^Fix, search: ^usages.Search, reach: coroutines.Reach, finding: coroutines.Finding) -> bool {
	refactor.begin(&fix.plan, search)
	fix.file = search.ctx.file
	fix.session = usages.session_for(search, fix.file)
	fix.reach = reach
	fix.finding = finding
	fix.found = refactor.scan(fix.session, fix.file, finding.start) or_return
	fix.library = library_for(fix) or_return
	#partial switch finding.rule {
	case .Pending_Defer:
		plan_deferred(fix) or_return
	case .Reused_Memory:
		plan_reused(fix) or_return
	case .Wrong_Release:
		plan_release(fix) or_return
	case:
		return false
	}
	return fix.reason == ""
}

@(private = "file")
library_for :: proc(fix: ^Fix) -> (directory: string, ok: bool) {
	names := request.read_import_names(fix.search.ctx, fix.file)
	for library in fix.reach.libraries {
		if library in names.known {
			return library, true
		}
	}
	if len(fix.reach.libraries) != 1 {
		return
	}
	return fix.reach.libraries[0], true
}
