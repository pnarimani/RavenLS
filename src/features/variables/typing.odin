package variables

import "../../refactor"
import "../../sema"
import "../../syntax"
import "core:odin/ast"

@(private)
Typing :: struct {
	found:   ^Inlining,
	value:   ^Value_Info,
	session: ^sema.Session,
	file:    ^syntax.File,
}

@(private)
is_typed_by_place :: proc(typing: Typing, path: []^ast.Node) -> bool {
	value := typing.value
	same_default := value.default_name == value.type
	at := len(path) - 1
	if at == 0 {
		return same_default
	}
	node := path[at]
	#partial switch parent in path[at - 1].derived {
	case ^ast.Paren_Expr:
		return is_typed_by_place(typing, path[:at])
	case ^ast.Unary_Expr:
		if parent.op.kind != .And {
			return is_typed_by_place(typing, path[:at])
		}
	case ^ast.Binary_Expr:
		return is_typed_by_operand(typing, parent, path)
	case ^ast.Ternary_If_Expr:
		if parent.cond == node {
			return same_default
		}
		return is_typed_beside(typing, parent.y if parent.x == node else parent.x)
	case ^ast.Ternary_When_Expr:
		if parent.cond == node {
			return same_default
		}
		return is_typed_beside(typing, parent.y if parent.x == node else parent.x)
	case ^ast.Call_Expr:
		if parent.expr == node {
			return true
		}
		operand, _ := sema.operand_of_expression(typing.session, typing.file, ast.unparen_expr(parent.expr))
		if operand.mode == .Type {
			converted := sema.type_of_expression(typing.session, typing.file, parent)
			return type_text_of(typing, converted) == value.type || value.constant != nil && same_default
		}
		if operand.mode == .Builtin {
			return is_typed_in_built_in(typing, parent, node)
		}
	case ^ast.Index_Expr:
		if parent.index == node {
			if key := refactor.key_type(sema.type_of_expression(typing.session, typing.file, parent.expr)); key != nil {
				return type_text_of(typing, key) == value.type
			}
			return value.constant != nil
		}
		return same_default
	case ^ast.Slice_Expr:
		if parent.expr == node {
			return same_default
		}
		return value.constant != nil
	}
	place := refactor.place_type(typing.session, typing.file, path, typing.found.target)
	if place.type == nil || !place.is_chosen && refactor.is_open_type(place.type) {
		return same_default
	}
	if place.is_chosen {
		return same_default && type_text_of(typing, place.type) == value.type
	}
	return is_of_value_type(typing, place.type)
}

@(private = "file")
type_text_of :: proc(typing: Typing, type: ^sema.Type) -> string {
	return sema.text_of_type(typing.session, type, context.temp_allocator)
}

@(private = "file")
is_of_value_type :: proc(typing: Typing, type: ^sema.Type) -> bool {
	element := refactor.scalar_of(type)
	if base := sema.base_type(type); base != nil {
		if matrix_type, is_matrix := base.variant.(sema.Matrix); is_matrix {
			element = matrix_type.element
		}
	}
	return type_text_of(typing, type) == typing.value.type || type_text_of(typing, element) == typing.value.type
}

@(private = "file")
is_typed_in_built_in :: proc(typing: Typing, call: ^ast.Call_Expr, node: ^ast.Node) -> bool {
	value := typing.value
	same_default := value.default_name == value.type
	if !refactor.is_computed_from_arguments(typing.session, typing.file, call) {
		return same_default
	}
	is_alone := true
	for argument in call.args {
		other := refactor.value_of_argument(argument)
		if cast(^ast.Node)argument == node || cast(^ast.Node)other == node {
			continue
		}
		if !is_untyped_operand(typing, other) {
			return type_text_of(typing, sema.type_of_expression(typing.session, typing.file, other)) == value.type
		}
		name, _ := refactor.dependence(typing.session, typing.file, other)
		is_alone &&= refactor.rank_of(name) <= refactor.rank_of(value.default_name)
	}
	return same_default && is_alone
}

@(private = "file")
is_untyped_operand :: proc(typing: Typing, expression: ^ast.Expr) -> bool {
	_, is_dependent := refactor.dependence(typing.session, typing.file, expression)
	return is_dependent || is_the_same_value(typing, expression)
}

@(private = "file")
is_the_same_value :: proc(typing: Typing, expression: ^ast.Expr) -> bool {
	ident, is_ident := ast.unparen_expr(expression).derived.(^ast.Ident)
	if !is_ident {
		return false
	}
	operand, ok := sema.operand_of_expression(typing.session, typing.file, ident)
	return ok && sema.is_target(typing.session, operand.symbol, typing.found.target)
}

@(private = "file")
is_typed_beside :: proc(typing: Typing, other: ^ast.Expr) -> bool {
	value := typing.value
	if !is_untyped_operand(typing, other) {
		return is_of_value_type(typing, sema.type_of_expression(typing.session, typing.file, other))
	}
	if value.default_name != value.type {
		return false
	}
	if is_the_same_value(typing, other) {
		return true
	}
	name, _ := refactor.dependence(typing.session, typing.file, other)
	return refactor.rank_of(name) <= refactor.rank_of(value.default_name)
}

@(private = "file")
is_typed_by_operand :: proc(typing: Typing, binary: ^ast.Binary_Expr, path: []^ast.Node) -> bool {
	value := typing.value
	same_default := value.default_name == value.type
	node := path[len(path) - 1]
	is_left := binary.left == node
	other := binary.right if is_left else binary.left
	#partial switch binary.op.kind {
	case .Shl, .Shr:
		if !is_left {
			return value.constant != nil
		}
		operand, ok := sema.operand_of_expression(typing.session, typing.file, other)
		if !(ok && operand.mode == .Constant || is_the_same_value(typing, other)) {
			return false
		}
		return is_typed_by_place(typing, path[:len(path) - 1]) if same_default else false
	case .Cmp_And, .Cmp_Or:
		return same_default
	case .In, .Not_In:
		place := refactor.place_type(typing.session, typing.file, path, typing.found.target)
		return type_text_of(typing, place.type) == value.type if is_left && place.type != nil else same_default
	}
	return is_typed_beside(typing, other)
}
