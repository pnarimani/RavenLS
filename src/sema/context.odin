package sema

import "../syntax"
import "core:odin/ast"
import "core:strings"

Without_Context :: struct {
	procedure:     ^ast.Proc_Lit,
	body:          ^ast.Block_Stmt,
	needs_context: bool,
}

without_context_at :: proc(session: ^Session, file: ^syntax.File, offset: int) -> (found: Without_Context, ok: bool) {
	is_written_without_context(syntax.path_at(file, offset, context.temp_allocator)) or_return
	place := visit_place(session, file, offset) or_return
	c := place.v.c
	#reverse for node, i in place.path {
		literal := node_as(node, ^ast.Proc_Lit) or_continue
		body := node_as(literal.body, ^ast.Block_Stmt) or_return
		if offset < body.pos.offset || offset > body.end.offset {
			return
		}
		inside := place.path[i + 1:]
		if convention_of(c, literal.type, nil) == "odin" || is_given_context(inside, offset) {
			return
		}
		return {literal, body, is_context_needed(place.file.package_, inside)}, !c.is_aborted
	}
	return
}

@(private = "file")
is_written_without_context :: proc(path: []^ast.Node) -> bool {
	#reverse for node in path {
		literal := node_as(node, ^ast.Proc_Lit) or_continue
		convention := literal.type.calling_convention.(string) or_return
		return strings.trim(convention, "\"`") != "odin"
	}
	return false
}

@(private = "file")
is_context_needed :: proc(package_: ^Package, path: []^ast.Node) -> bool {
	for node, i in path {
		#partial switch found in node.derived {
		case ^ast.Implicit:
			if found.tok.kind == .Context && !(i > 0 && is_assigned(path[i - 1], node)) {
				return true
			}
		case ^ast.Selector_Expr:
			if is_part_of_context(found.expr) {
				return true
			}
		case ^ast.Call_Expr:
			if takes_context(package_, found) {
				return true
			}
		}
	}
	return false
}

@(private = "file")
is_part_of_context :: proc(expression: ^ast.Expr) -> bool {
	#partial switch node in expression.derived {
	case ^ast.Implicit:
		return node.tok.kind == .Context
	case ^ast.Selector_Expr:
		return is_part_of_context(node.expr)
	}
	return false
}

@(private = "file")
is_assigned :: proc(parent, node: ^ast.Node) -> bool {
	assignment := node_as(parent, ^ast.Assign_Stmt) or_return
	for target in assignment.lhs {
		if (^ast.Node)(target) == node {
			return true
		}
	}
	return false
}

@(private = "file")
takes_context :: proc(package_: ^Package, call: ^ast.Call_Expr) -> bool {
	resolution, is_resolved := package_.calls[call]
	if !is_resolved || len(resolution.candidates) == 0 {
		return false
	}
	candidates := resolution.candidates[:1] if resolution.outcome == .Selected else resolution.candidates
	for candidate in candidates {
		procedure := variant_of(candidate.type, Procedure)
		if procedure == nil || procedure.convention != "odin" {
			return false
		}
	}
	return true
}
