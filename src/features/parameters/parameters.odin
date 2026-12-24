package parameters

import "../../lsp"
import "../../refactor"
import "../../request"
import "../../syntax"
import "../../text"
import "../../usages"
import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"

FEATURE := request.Feature {
	code_actions = {offer = offer, resolve = resolve, kinds = KINDS},
}

@(private = "file")
KINDS := []string{lsp.REFACTOR_EXTRACT, lsp.REFACTOR_REWRITE}

@(private = "file")
DELETE :: "delete_parameter"

@(private = "file")
EXTRACT :: "extract_parameter"

@(private = "file")
EXTRACT_ALL :: "extract_parameter_all"

@(private = "file")
EXTRACT_DEFAULT :: "extract_parameter_default"

@(private = "file")
TITLE_EXTRACT :: "Extract parameter"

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
	wants_extract := request.is_code_action_wanted(lsp.REFACTOR_EXTRACT, params.ctx.only)
	wants_rewrite := request.is_code_action_wanted(lsp.REFACTOR_REWRITE, params.ctx.only)
	if !wants_extract && !wants_rewrite {
		return nil
	}
	start, end := request.offset_at(ctx, params.range.start), request.offset_at(ctx, params.range.end)
	actions := make([dynamic]lsp.Code_Action)
	if wants_extract && start < end {
		offer_extraction(ctx, start, end, &actions)
	}
	if wants_rewrite {
		offer_deletion(ctx, start, end, &actions)
	}
	return actions[:]
}

@(private = "file")
offer_extraction :: proc(ctx: ^request.Context, start, end: int, actions: ^[dynamic]lsp.Code_Action) {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	x, reason, is_offered := analyze(&search, ctx.file, start, end)
	if !is_offered {
		return
	}
	if reason != nil {
		refactor.append_disabled(ctx, actions, TITLE_EXTRACT, lsp.REFACTOR_EXTRACT, reason.?)
		return
	}
	offer_variant(&search, TITLE_EXTRACT, EXTRACT, start, end, actions)
	places, all_reason := occurrences_of(&x)
	if len(places) > 1 {
		title := fmt.aprintf("%s, replace %d occurrences", TITLE_EXTRACT, len(places))
		offer_variant(&search, title, EXTRACT_ALL, start, end, actions)
	} else if all_reason != nil {
		title := fmt.aprintf("%s, replace all occurrences", TITLE_EXTRACT)
		refactor.append_disabled(ctx, actions, title, lsp.REFACTOR_EXTRACT, all_reason.?)
	}
	if x.is_constant && len(x.uses) == 0 {
		title := fmt.aprintf("%s with a default value", TITLE_EXTRACT)
		offer_variant(&search, title, EXTRACT_DEFAULT, start, end, actions)
	}
}

@(private = "file")
offer_variant :: proc(search: ^usages.Search, title, data: string, start, end: int, actions: ^[dynamic]lsp.Code_Action) {
	ctx := search.ctx
	action := lsp.Code_Action{title = title, kind = lsp.REFACTOR_EXTRACT}
	edit: lsp.Workspace_Edit
	position: lsp.Position
	reason: string
	is_planned: bool
	is_later := refactor.can_resolve_later(ctx.client)
	if is_later {
		position, reason, is_planned = plan_here(search, data, start, end)
	} else {
		edit, position, reason, is_planned = plan_and_write(ctx, data, start, end)
	}
	if !is_planned {
		return
	}
	if reason != "" {
		refactor.append_disabled(ctx, actions, title, lsp.REFACTOR_EXTRACT, reason)
		return
	}
	action.command = refactor.rename_command(ctx.file.uri, position)
	if is_later {
		action.data = refactor.data_of(ctx, data, start, end)
	} else {
		action.edit = edit
	}
	append(actions, action)
}

@(private = "file")
plan_here :: proc(search: ^usages.Search, action: string, start, end: int) -> (position: lsp.Position, reason: string, ok: bool) {
	r := Refactoring{only = search.ctx.file}
	refactor.begin(&r.plan, search)
	if !plan_action(&r, action, start, end) {
		return
	}
	if r.reason != "" {
		return {}, r.reason, true
	}
	return position_after(&r.plan, r.only, r.renamed_at), "", true
}

@(private = "file")
plan_action :: proc(r: ^Refactoring, action: string, start, end: int) -> (is_planned: bool) {
	switch action {
	case DELETE:
		return plan_delete(r, start, end)
	case EXTRACT:
		return plan_extraction(r, start, end, .One)
	case EXTRACT_ALL:
		return plan_extraction(r, start, end, .All)
	case EXTRACT_DEFAULT:
		return plan_extraction(r, start, end, .Default)
	}
	return
}

@(private = "file")
position_after :: proc(plan: ^refactor.Plan, file: ^syntax.File, offset: int) -> lsp.Position {
	code := refactor.new_text_of(plan, file)
	moved := refactor.new_offset(plan, file.path, offset)
	return text.position_at(code, text.line_starts(code), moved, plan.search.ctx.client.encoding)
}

@(private = "file")
plan_and_write :: proc(ctx: ^request.Context, action: string, start, end: int) -> (edit: lsp.Workspace_Edit, position: lsp.Position, reason: string, ok: bool) {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	r: Refactoring
	refactor.begin(&r.plan, &search)
	if !plan_action(&r, action, start, end) {
		return
	}
	if r.reason != "" {
		return {}, {}, r.reason, true
	}
	if action != DELETE {
		position = position_after(&r.plan, ctx.file, r.renamed_at)
	}
	return refactor.workspace_edit(ctx, &r.plan), position, "", true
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
	edit, _, reason, is_planned := plan_and_write(ctx, DELETE, start, end)
	if !is_planned {
		return
	}
	if reason != "" {
		refactor.append_disabled(ctx, actions, TITLE, lsp.REFACTOR_REWRITE, reason)
		return
	}
	action.edit = edit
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
	edit, _, reason, is_planned := plan_and_write(ctx, data.action, data.start, data.end)
	if !is_planned {
		return action
	}
	if reason != "" {
		request.fail(ctx, .Request_Failed, reason)
		return action
	}
	resolved := action
	resolved.edit = edit
	return resolved
}
