package variables

import "../../refactor"
import "../../sema"
import "core:fmt"
import "core:odin/ast"

@(private)
is_open_type :: proc(type: ^sema.Type) -> bool {
	#partial switch variant in type.variant {
	case sema.Generic:
		return true
	case sema.Basic:
		return variant.name == "any" || sema.default_type(type) != type
	}
	return false
}

@(private)
context_dependence :: proc(session: ^sema.Session, found: ^refactor.Scan, node: ^ast.Expr) -> (default_name: string, is_dependent: bool) {
	if node == nil {
		return
	}
	#partial switch value in node.derived {
	case ^ast.Basic_Lit:
		#partial switch value.tok.kind {
		case .Integer:
			return "int", true
		case .Float:
			return "f64", true
		case .String:
			return "string", true
		case .Rune:
			return "rune", true
		case .Imag:
			return "complex128", true
		}
	case ^ast.Ident:
		return untyped_constant(session, found, value)
	case ^ast.Selector_Expr:
		return untyped_constant(session, found, value.field)
	case ^ast.Implicit_Selector_Expr, ^ast.Auto_Cast:
		return "", true
	case ^ast.Comp_Lit:
		return "", value.type == nil
	case ^ast.Paren_Expr:
		return context_dependence(session, found, value.expr)
	case ^ast.Unary_Expr:
		if value.op.kind != .And {
			return context_dependence(session, found, value.expr)
		}
	case ^ast.Ternary_If_Expr:
		return both_dependent(session, found, value.x, value.y)
	case ^ast.Ternary_When_Expr:
		return both_dependent(session, found, value.x, value.y)
	case ^ast.Binary_Expr:
		#partial switch value.op.kind {
		case .Shl, .Shr:
			return context_dependence(session, found, value.left)
		case .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq, .In, .Not_In:
			if _, is_untyped := both_dependent(session, found, value.left, value.right); is_untyped {
				return "bool", true
			}
			return
		}
		return both_dependent(session, found, value.left, value.right)
	}
	return
}

@(private = "file")
both_dependent :: proc(session: ^sema.Session, found: ^refactor.Scan, left, right: ^ast.Expr) -> (default_name: string, is_dependent: bool) {
	first := context_dependence(session, found, left) or_return
	second := context_dependence(session, found, right) or_return
	if second == "f64" || first == "" {
		return second, true
	}
	return first, true
}

@(private = "file")
untyped_constant :: proc(session: ^sema.Session, found: ^refactor.Scan, ident: ^ast.Ident) -> (default_name: string, is_dependent: bool) {
	name := refactor.name_at(found, ident.pos.offset)
	if name == nil || name.written == nil || name.written.kind != .Constant {
		return
	}
	type := sema.type_of(session, name.written)
	if type == nil {
		return
	}
	basic := sema.default_type(type)
	if basic == type {
		return
	}
	return sema.text_of_type(session, basic), true
}

@(private)
earlier_parts_problem :: proc(found: ^refactor.Scan, effects: refactor.Effects, parent, child: ^ast.Node) -> refactor.Reason {
	parts := make([dynamic]^ast.Node, context.temp_allocator)
	#partial switch node in parent.derived {
	case ^ast.Binary_Expr:
		append(&parts, node.left)
	case ^ast.Call_Expr:
		for argument in node.args {
			append(&parts, argument)
		}
	case ^ast.Comp_Lit:
		for element in node.elems {
			append(&parts, element)
		}
	case ^ast.Value_Decl:
		for value in node.values {
			append(&parts, value)
		}
	case ^ast.Assign_Stmt:
		for value in node.rhs {
			append(&parts, value)
		}
	case ^ast.Return_Stmt:
		for result in node.results {
			append(&parts, result)
		}
	case ^ast.If_Stmt:
		append(&parts, node.init)
	case ^ast.Switch_Stmt:
		append(&parts, node.init)
	case ^ast.Index_Expr:
		append(&parts, node.expr)
	}
	for part in parts {
		if part == nil || part.end.offset > child.pos.offset {
			continue
		}
		earlier := refactor.effects_of(found, part)
		if earlier.calls != "" {
			return fmt.aprintf("'%s' is called before it, and would be called after", earlier.calls)
		}
		if earlier.reads_memory && effects.calls != "" {
			return fmt.aprintf("'%s' may change what is read before it", effects.calls)
		}
	}
	return nil
}

@(private)
runs_later_reason :: proc(callee: string) -> refactor.Reason {
	return fmt.aprintf("'%s' runs something at the end of the block around it, so the call stays where it is", callee)
}

@(private)
unknown_name :: proc(found: ^refactor.Scan, node: ^ast.Node) -> (name: string, is_unknown: bool) {
	for &used in refactor.names_within(found, node.pos.offset, node.end.offset) {
		if used.written == nil && !refactor.is_member(&used) {
			return found.file.text[used.start:used.end], true
		}
	}
	return
}
