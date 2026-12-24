package invert_if

import "../../lsp"
import "../../request"
import "../../syntax"
import "core:odin/ast"
import "core:strings"

FEATURE := request.Feature {
	code_actions = {offer = offer, kinds = KINDS},
}

@(private = "file")
KINDS := []string{lsp.REFACTOR_REWRITE}

@(private = "file")
TITLE :: "Invert if"

@(private = "file")
SWAP_TITLE :: "Invert if and swap the branches"

@(private = "file")
WHEN_TITLE :: "Invert when"

@(private)
Choice :: struct {
	condition:       ^ast.Expr,
	body, otherwise: ^ast.Stmt,
	init:            ^ast.Stmt,
	label:           ^ast.Expr,
	statement:       ^ast.Stmt,
	start:           int,
	is_when:         bool,
	path:            []^ast.Node,
}

@(private)
Edit :: struct {
	start, end: int,
	text:       string,
}

@(private)
Plan :: struct {
	edit:    Edit,
	problem: string,
}

@(private = "file")
offer :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	if !request.is_code_action_wanted(lsp.REFACTOR_REWRITE, params.ctx.only) {
		return nil
	}
	choice, is_found := choice_at(ctx.file, request.offset_at(ctx, params.range.start))
	if !is_found || is_broken(ctx.file, choice.path[0]) {
		return nil
	}
	actions := make([dynamic]lsp.Code_Action)
	if choice.is_when {
		if choice.otherwise != nil {
			append(&actions, action_of(ctx, choice, WHEN_TITLE, plan_swap(ctx, choice)))
		}
		return actions[:]
	}
	if choice.otherwise == nil {
		around := surroundings_of(choice)
		if guard, is_guard := guard_of(ctx, choice, around); is_guard {
			append(&actions, action_of(ctx, choice, TITLE, plan_wrap(ctx, choice, around, guard)))
			return actions[:]
		}
		if exit, is_possible := exit_of(ctx, choice, around); is_possible {
			append(&actions, action_of(ctx, choice, TITLE, plan_exit(ctx, choice, around, exit)))
			append(&actions, action_of(ctx, choice, SWAP_TITLE, plan_swap(ctx, choice)))
			return actions[:]
		}
	}
	append(&actions, action_of(ctx, choice, TITLE, plan_swap(ctx, choice)))
	return actions[:]
}

@(private = "file")
action_of :: proc(ctx: ^request.Context, choice: Choice, title: string, plan: Plan) -> lsp.Code_Action {
	action := lsp.Code_Action {
		title = title,
		kind  = lsp.REFACTOR_REWRITE,
	}
	problem := plan.problem
	if problem == "" && !is_parsed_again(ctx, choice.path[0], plan.edit) {
		problem = "the result would have a syntax error"
	}
	if problem != "" {
		action.disabled = lsp.Disabled_Reason{problem}
		return action
	}
	edits := make([]lsp.Text_Edit, 1)
	edits[0] = {request.range_of(ctx, ctx.file, plan.edit.start, plan.edit.end), plan.edit.text}
	changes := make(map[string][]lsp.Text_Edit)
	changes[ctx.file.uri] = edits
	action.edit = lsp.Workspace_Edit{changes = changes}
	return action
}

@(private = "file")
choice_at :: proc(file: ^syntax.File, offset: int) -> (choice: Choice, ok: bool) {
	path := syntax.path_at(file, offset)
	#reverse for node, i in path {
		#partial switch found in node.derived {
		case ^ast.If_Stmt:
			choice = {
				condition = found.cond,
				body      = found.body,
				otherwise = found.else_stmt,
				init      = found.init,
				label     = found.label,
				statement = found,
			}
		case ^ast.When_Stmt:
			choice = {
				condition = found.cond,
				body      = found.body,
				otherwise = found.else_stmt,
				statement = found,
				is_when   = true,
			}
		case:
			continue
		}
		if choice.condition == nil || choice.body == nil || offset < syntax.first_offset(node) || offset > choice.body.pos.offset {
			continue
		}
		choice.start = choice.statement.pos.offset
		choice.path = path[:i + 1]
		return choice, true
	}
	return {}, false
}

@(private = "file")
is_broken :: proc(file: ^syntax.File, declaration: ^ast.Node) -> bool {
	start, end := syntax.extent_of(declaration)
	for error in syntax.errors(file) {
		if start <= error.offset && error.offset <= end + 1 {
			return true
		}
	}
	return false
}

@(private = "file")
is_parsed_again :: proc(ctx: ^request.Context, declaration: ^ast.Node, edit: Edit) -> bool {
	HEADER :: "package inverted\n"
	start, end := syntax.extent_of(declaration)
	start = min(start, edit.start)
	end = max(end, edit.end)
	code := ctx.file.text
	result := strings.concatenate({HEADER, code[start:edit.start], edit.text, code[edit.end:end], "\n"})
	parsed := syntax.create(ctx.view.sources.pool, ctx.file.path, ctx.file.version, result)
	defer syntax.release(parsed)
	return len(syntax.errors(parsed)) == 0
}
