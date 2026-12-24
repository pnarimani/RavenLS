package using_actions

import "../../lsp"
import "../../request"
import "../../syntax"
import "core:odin/ast"
import "core:strings"

FEATURE := request.Feature {
	code_actions = {offer = offer, kinds = KINDS},
}

@(private = "file")
KINDS := []string{lsp.QUICK_FIX, lsp.REFACTOR_REWRITE}

@(private = "file")
offer :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	target, is_found := using_at(ctx.file, request.offset_at(ctx, params.range.start))
	if !is_found {
		return nil
	}
	actions := make([dynamic]lsp.Code_Action)
	if !target.is_always_allowed && request.is_code_action_wanted(lsp.QUICK_FIX, params.ctx.only) {
		if action, is_needed := enable_using(ctx, params); is_needed {
			append(&actions, action)
		}
	}
	if request.is_code_action_wanted(lsp.REFACTOR_REWRITE, params.ctx.only) {
		append(&actions, make_names_explicit(ctx, target))
	}
	return actions[:]
}

@(private)
Using :: struct {
	start, end:        int,
	keyword_end:       int,
	declaration:       ^ast.Node,
	expressions:       []^ast.Expr,
	names:             []^ast.Expr,
	is_always_allowed: bool,
	is_only_statement: bool,
}

@(private = "file")
using_at :: proc(file: ^syntax.File, offset: int) -> (target: Using, ok: bool) {
	path := syntax.path_at(file, behind_keyword(file.text, offset))
	if len(path) == 0 {
		return
	}
	target.declaration = path[0]
	#reverse for node, i in path {
		#partial switch found in node.derived {
		case ^ast.Using_Stmt:
			target.expressions = found.list
			target.start, target.end = found.pos.offset, found.end.offset
			if len(found.list) == 0 {
				return
			}
			target.keyword_end = found.list[0].pos.offset
			target.is_only_statement = i == 0 || !is_in_list(path[i - 1])
			return target, true
		case ^ast.Value_Decl:
			if !found.is_using || i == 0 || len(found.names) == 0 {
				return
			}
			target.is_always_allowed = true
			target.names = found.names
			target.keyword_end = found.names[0].pos.offset
			target.start = start_of_keyword(file.text, 0, target.keyword_end) or_return
			target.end = found.end.offset
			return target, true
		case ^ast.Field:
			if .Using not_in found.flags || i < 2 || len(found.names) == 0 || !is_parameter(path[:i]) {
				return
			}
			target.names = found.names
			target.keyword_end = found.names[0].pos.offset
			target.start = start_of_keyword(file.text, path[i - 1].pos.offset, target.keyword_end) or_return
			target.end = found.end.offset
			return target, true
		case ^ast.Block_Stmt, ^ast.Proc_Lit, ^ast.Struct_Type:
			return
		}
	}
	return
}

@(private = "file")
is_in_list :: proc(parent: ^ast.Node) -> bool {
	#partial switch node in parent.derived {
	case ^ast.Block_Stmt:
		return !node.uses_do
	case ^ast.Case_Clause:
		return true
	}
	return false
}

@(private = "file")
behind_keyword :: proc(text: string, offset: int) -> int {
	KEYWORD :: "using"
	for start in max(offset - len(KEYWORD), 0) ..= offset {
		if strings.has_prefix(text[start:], KEYWORD) {
			end := start + len(KEYWORD)
			name := strings.trim_left_space(text[end:])
			return len(text) - len(name) if len(name) < len(text) - end else offset
		}
	}
	return offset
}

@(private = "file")
is_parameter :: proc(path: []^ast.Node) -> bool {
	_, is_list := path[len(path) - 1].derived.(^ast.Field_List)
	_, is_procedure := path[len(path) - 2].derived.(^ast.Proc_Type)
	return is_list && is_procedure
}

@(private = "file")
start_of_keyword :: proc(text: string, from, name_start: int) -> (start: int, ok: bool) {
	found := strings.last_index(text[from:name_start], "using")
	return from + found, found >= 0
}
