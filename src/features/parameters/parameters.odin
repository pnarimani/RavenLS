package parameters

import "../../lsp"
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
KINDS := []string{lsp.REFACTOR_REWRITE}

@(private = "file")
DELETE :: "delete_parameter"

@(private = "file")
Selected :: struct {
	procedure: Procedure,
	path:      []^ast.Node,
	at:        int,
}

@(private = "file")
parameter_at :: proc(file: ^syntax.File, start, end: int) -> (selected: Selected, ok: bool) {
	path := refactor.path_around(file, start, end)
	#reverse for node, i in path {
		literal, is_procedure := node.derived.(^ast.Proc_Lit)
		if !is_procedure || literal.type == nil || literal.type.params == nil {
			continue
		}
		procedure, at := procedure_at(path, i) or_continue
		for parameter, index in procedure.parameters {
			if parameter.ident == nil {
				continue
			}
			first, last := syntax.extent_of(parameter.ident)
			if len(parameter.field.names) == 1 {
				span := field_span(file.text, parameter.field)
				first, last = span[0], span[1]
			}
			if first <= start && end <= last {
				return {procedure, path[:at + 1], index}, true
			}
		}
		return
	}
	return
}

@(private = "file")
offer :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	if !request.is_code_action_wanted(lsp.REFACTOR_REWRITE, params.ctx.only) {
		return nil
	}
	start, end := request.offset_at(ctx, params.range.start), request.offset_at(ctx, params.range.end)
	actions := make([dynamic]lsp.Code_Action)
	offer_deletion(ctx, start, end, &actions)
	return actions[:]
}

@(private = "file")
offer_deletion :: proc(ctx: ^request.Context, start, end: int, actions: ^[dynamic]lsp.Code_Action) {
	selected, is_found := parameter_at(ctx.file, start, end)
	if !is_found {
		return
	}
	TITLE :: "Delete parameter"
	problem, is_refused := declaration_problem(selected.procedure, selected.path).?
	if !is_refused {
		search: usages.Search
		usages.begin(&search, ctx)
		defer usages.end(&search)
		session := usages.session_for(&search, ctx.file)
		_, offset, reason := uses_of_parameter(session, ctx.file, selected.procedure, selected.at)
		if reason != "" {
			problem = fmt.aprintf("%s, in %s", reason, refactor.place_of(&search, ctx.file, offset))
		}
	}
	if problem != "" {
		refactor.append_disabled(ctx, actions, TITLE, lsp.REFACTOR_REWRITE, problem)
		return
	}
	action := lsp.Code_Action{title = TITLE, kind = lsp.REFACTOR_REWRITE}
	if refactor.can_resolve_later(ctx.client) {
		action.data = refactor.data_of(ctx, DELETE, start, end)
		append(actions, action)
		return
	}
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	r: Refactoring
	refactor.begin(&r.plan, &search)
	if !plan_delete(&r, start, end) {
		return
	}
	if r.reason != "" {
		refactor.append_disabled(ctx, actions, TITLE, lsp.REFACTOR_REWRITE, r.reason)
		return
	}
	action.edit = refactor.workspace_edit(ctx, &r.plan)
	append(actions, action)
}

@(private = "file")
plan_delete :: proc(r: ^Refactoring, start, end: int) -> (is_planned: bool) {
	ctx := r.search.ctx
	selected, is_found := parameter_at(ctx.file, start, end)
	if !is_found {
		refactor.refuse(r, "there is no parameter here")
		return true
	}
	procedure := selected.procedure
	subject, is_known := usages.subject_at(r.search, ctx.file, procedure.name.pos.offset)
	if !is_known {
		refactor.refusef(r, "the usages of '%s' cannot be found", procedure.name.name)
		return true
	}
	r.subject = subject
	if subject.reach != .File && !request.take_turn(ctx) {
		return false
	}
	r.signature = slice.clone(procedure.parameters)
	for &parameter in r.signature {
		parameter.name = strings.clone(parameter.name)
	}
	deletion := Deletion{selected.at, r.signature[selected.at].name}
	if gather(r) {
		plan_deletion(r, &deletion)
	}
	if r.reason == "" && !request.is_cancelled(ctx) {
		refactor.check(&r.plan)
	}
	return !request.is_cancelled(ctx)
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
	r: Refactoring
	refactor.begin(&r.plan, &search)
	if !plan_delete(&r, data.start, data.end) {
		return action
	}
	if r.reason != "" {
		request.fail(ctx, .Request_Failed, r.reason)
		return action
	}
	resolved := action
	resolved.edit = refactor.workspace_edit(ctx, &r.plan)
	return resolved
}
