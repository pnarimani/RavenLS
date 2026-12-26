package readonly_pointers

import "../../callers"
import "../../lsp"
import "../../pointer_parameters"
import "../../refactor"
import "../../request"
import "../../syntax"
import "../../usages"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

FEATURE := request.Feature {
	code_actions = {offer = offer, resolve = resolve, kinds = KINDS},
}

@(private = "file")
KINDS := []string{lsp.QUICK_FIX}

@(private = "file")
ACTION :: "pass_by_value"

@(private)
Change :: struct {
	using callers: callers.Callers,
	at:            int,
	name:          string,
}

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
		change := new(Change)
		if !plan_change(change, &search, finding) {
			continue
		}
		if change.reason != "" {
			refactor.append_disabled(ctx, &actions, title, lsp.QUICK_FIX, change.reason)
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
		change := new(Change)
		if !plan_change(change, &search, finding) {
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
	if !request.is_cancelled(ctx) {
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

@(private = "file")
plan_change :: proc(change: ^Change, search: ^usages.Search, finding: pointer_parameters.Finding) -> (is_planned: bool) {
	ctx := search.ctx
	refactor.begin(&change.plan, search)
	change.name = finding.name
	subject, is_known := usages.subject_at(search, ctx.file, finding.procedure)
	procedure, is_found := procedure_of(ctx.file, finding.parameter)
	if !is_known || !is_found {
		refactor.refusef(change, "the usages of '%s' cannot be found", finding.name)
		return true
	}
	change.subject = subject
	if subject.reach != .File && !request.take_turn(ctx) {
		return false
	}
	change.at = -1
	change.signature = slice.clone(procedure.parameters)
	for &parameter, i in change.signature {
		parameter.name = strings.clone(parameter.name)
		if parameter.ident != nil && parameter.ident.pos.offset == finding.parameter {
			change.at = i
		}
	}
	if change.at < 0 {
		refactor.refusef(change, "the parameter '%s' cannot be read", finding.name)
		return true
	}
	if callers.gather(change) && callers.for_each_file(change, change, change_file) {
		callers.watch_calls(change)
		if !request.is_cancelled(ctx) {
			refactor.check(&change.plan)
		}
	}
	return !request.is_cancelled(ctx)
}

@(private = "file")
procedure_of :: proc(file: ^syntax.File, parameter: int) -> (procedure: callers.Procedure, ok: bool) {
	path := refactor.path_around(file, parameter, parameter)
	#reverse for node, i in path {
		if _, is_literal := node.derived.(^ast.Proc_Lit); is_literal {
			procedure, _ = callers.procedure_at(path, i) or_return
			return procedure, true
		}
	}
	return
}

@(private = "file")
change_file :: proc(change: ^Change, work: ^callers.File_Work, data: ^Change) {
	for declaration in work.declarations {
		change_declaration(change, work, declaration)
		if change.reason != "" {
			return
		}
	}
	for call in work.calls {
		change_call(change, work, call)
		if change.reason != "" {
			return
		}
	}
}
