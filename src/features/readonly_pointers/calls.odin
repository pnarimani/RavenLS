package readonly_pointers

import "../../callers"
import "../../refactor"
import "../../sema"
import "core:fmt"
import "core:odin/ast"

@(private)
change_call :: proc(change: ^Change, work: ^callers.File_Work, found: callers.Found_Call) {
	is_ours, is_read := callers.read_call(change, work, found)
	if !is_read || !is_ours {
		return
	}
	offset := found.call.pos.offset
	for argument in callers.read_arguments(work.session, work.file, found.call) {
		covers := argument.name == "" && argument.count > 1 && argument.slot <= change.at && change.at < argument.slot + argument.count
		if covers {
			callers.refuse_declaration(change, work, offset, fmt.aprintf("one value of a call is the argument of '%s'", change.name))
			return
		}
		if callers.parameter_of(change.signature, argument) == change.at {
			change_argument(change, work, found, argument.value)
			return
		}
	}
	callers.refuse_declaration(change, work, offset, fmt.aprintf("a call gives no argument for '%s'", change.name))
}

@(private = "file")
change_argument :: proc(change: ^Change, work: ^callers.File_Work, found: callers.Found_Call, value: ^ast.Expr) {
	offset := value.pos.offset
	bare := ast.unparen_expr(value)
	if ident, is_ident := bare.derived.(^ast.Ident); is_ident && ident.name == "nil" {
		callers.refuse_declaration(change, work, offset, "a call passes 'nil'")
		return
	}
	if !is_pointer_to_parameter(change, work, found, value) {
		callers.refuse_declaration(change, work, offset, "an argument is not a pointer to the type of the parameter")
		return
	}
	if unary, is_unary := bare.derived.(^ast.Unary_Expr); is_unary && unary.op.kind == .And {
		if reads_map(work, unary.expr) {
			callers.refuse_declaration(change, work, offset, "a call passes the address of a map entry, which may be nil")
			return
		}
		refactor.replace(&change.plan, work.file, unary.op.pos.offset, unary.expr.pos.offset, "")
		return
	}
	#partial switch _ in value.derived {
	case ^ast.Ident, ^ast.Selector_Expr, ^ast.Index_Expr, ^ast.Matrix_Index_Expr, ^ast.Call_Expr, ^ast.Selector_Call_Expr, ^ast.Paren_Expr, ^ast.Deref_Expr, ^ast.Slice_Expr, ^ast.Type_Assertion:
		refactor.replace(&change.plan, work.file, value.end.offset, value.end.offset, "^")
	case:
		refactor.replace(&change.plan, work.file, offset, offset, "(")
		refactor.replace(&change.plan, work.file, value.end.offset, value.end.offset, ")^")
	}
}

@(private = "file")
is_pointer_to_parameter :: proc(change: ^Change, work: ^callers.File_Work, found: callers.Found_Call, value: ^ast.Expr) -> bool {
	call := sema.call_at(work.session, work.file, found.call.open.offset + 1)
	if len(call.candidates) == 0 {
		return false
	}
	signature := sema.base_type(sema.type_of(work.session, call.candidates[0].symbol))
	if signature == nil {
		return false
	}
	procedure := signature.variant.(sema.Procedure) or_return
	if change.at >= len(procedure.parameters) {
		return false
	}
	expected := sema.base_type(sema.type_of(work.session, procedure.parameters[change.at]))
	given := sema.base_type(sema.type_between(work.session, work.file, value.pos.offset, value.end.offset))
	if expected == nil || given == nil {
		return false
	}
	wanted := expected.variant.(sema.Pointer) or_return
	passed := given.variant.(sema.Pointer) or_return
	return sema.is_same_type(work.session, wanted.element, passed.element)
}

@(private = "file")
reads_map :: proc(work: ^callers.File_Work, expression: ^ast.Expr) -> bool {
	current := expression
	for current != nil {
		#partial switch node in current.derived {
		case ^ast.Paren_Expr:
			current = node.expr
		case ^ast.Selector_Expr:
			current = node.expr
		case ^ast.Index_Expr:
			type := sema.base_type(sema.type_between(work.session, work.file, node.expr.pos.offset, node.expr.end.offset))
			if type == nil {
				return true
			}
			if _, is_map := type.variant.(sema.Map); is_map {
				return true
			}
			current = node.expr
		case:
			return false
		}
	}
	return false
}
