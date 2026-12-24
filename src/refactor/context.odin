package refactor

import "../sema"
import "core:odin/ast"

written_type :: proc(found: ^Scan, path: []^ast.Node) -> (type: ^sema.Type, written_as: string, reason: Reason) {
	value := ast.unparen_expr(cast(^ast.Expr)path[len(path) - 1])
	default_name, is_dependent := context_dependence(found, value)
	if !is_dependent {
		return
	}
	start, end := value.pos.offset, value.end.offset
	if is_shift_amount(path) {
		return nil, "uint", nil
	}
	given := context_type(found, path, len(path) - 1)
	if given != nil && !fits_default(given, default_name) {
		given = nil
	}
	if given != nil {
		if default_name != "" && sema.text_of_type(found.session, given) == default_name {
			return
		}
		return given, "", nil
	}
	if default_name != "" {
		return
	}
	own := sema.type_between(found.session, found.file, start, end)
	if own == nil {
		return nil, "", "the type of the expression is unknown"
	}
	return own, "", nil
}

@(private = "file")
is_shift_amount :: proc(path: []^ast.Node) -> bool {
	for i := len(path) - 1; i > 0; i -= 1 {
		#partial switch parent in path[i - 1].derived {
		case ^ast.Paren_Expr:
		case ^ast.Binary_Expr:
			return (parent.op.kind == .Shl || parent.op.kind == .Shr) && parent.right == path[i]
		case:
			return false
		}
	}
	return false
}

fits_default :: proc(type: ^sema.Type, default_name: string) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	#partial switch variant in base.variant {
	case sema.Generic:
		return false
	case sema.Union:
		return true
	case sema.Basic:
		if variant.name == "any" || .Untyped in variant.families {
			return false
		}
		switch default_name {
		case "int":
			return variant.families & sema.NUMERIC != {}
		case "rune":
			return .Rune in variant.families || .Integer in variant.families
		case "f64":
			return .Float in variant.families || .Complex in variant.families || .Quaternion in variant.families
		case "string":
			return .String in variant.families
		case "bool":
			return .Boolean in variant.families
		case "complex128":
			return .Complex in variant.families || .Quaternion in variant.families
		}
		return true
	}
	return default_name == ""
}

@(private = "file")
context_type :: proc(found: ^Scan, path: []^ast.Node, at: int) -> ^sema.Type {
	if at == 0 {
		return nil
	}
	node := path[at]
	#partial switch parent in path[at - 1].derived {
	case ^ast.Paren_Expr:
		return context_type(found, path, at - 1)
	case ^ast.Unary_Expr:
		if parent.op.kind == .And {
			return nil
		}
		return context_type(found, path, at - 1)
	case ^ast.Binary_Expr:
		return operand_context(found, path, parent, node, at)
	case ^ast.Ternary_If_Expr:
		if parent.cond == node {
			return nil
		}
		return typed(found, parent.y if parent.x == node else parent.x) or_else context_type(found, path, at - 1)
	case ^ast.Ternary_When_Expr:
		if parent.cond == node {
			return nil
		}
		return typed(found, parent.y if parent.x == node else parent.x) or_else context_type(found, path, at - 1)
	case ^ast.Or_Else_Expr:
		if parent.y == node {
			return typed(found, parent.x) or_else nil
		}
		return context_type(found, path, at - 1)
	case ^ast.Index_Expr:
		return index_context(found, parent, node)
	case ^ast.Slice_Expr, ^ast.If_Stmt, ^ast.For_Stmt, ^ast.Range_Stmt, ^ast.Switch_Stmt, ^ast.When_Stmt, ^ast.Expr_Stmt:
		return nil
	case ^ast.Call_Expr:
		return argument_context(found, parent, node)
	case ^ast.Value_Decl:
		if parent.type == nil {
			return nil
		}
		return sema.type_between(found.session, found.file, parent.type.pos.offset, parent.type.end.offset)
	case ^ast.Assign_Stmt:
		for value, i in parent.rhs {
			if value == node && i < len(parent.lhs) {
				return typed(found, parent.lhs[i]) or_else nil
			}
		}
		return nil
	case ^ast.Case_Clause:
		if at >= 3 {
			if switched, is_switch := path[at - 3].derived.(^ast.Switch_Stmt); is_switch && switched.cond != nil {
				return typed(found, switched.cond) or_else nil
			}
		}
		return nil
	}
	return hinted(found, node)
}

@(private = "file")
hinted :: proc(found: ^Scan, node: ^ast.Node) -> ^sema.Type {
	expected := sema.expected_between(found.session, found.file, node.pos.offset, node.end.offset)
	if expected == nil {
		expected = sema.expected_type_at(found.session, found.file, node.pos.offset)
	}
	return expected
}

@(private = "file")
typed :: proc(found: ^Scan, expression: ^ast.Expr) -> (type: ^sema.Type, ok: bool) {
	if expression == nil {
		return
	}
	if _, is_dependent := context_dependence(found, expression); is_dependent {
		return
	}
	type = sema.type_between(found.session, found.file, expression.pos.offset, expression.end.offset)
	return type, type != nil && sema.default_type(type) == type
}

@(private = "file")
operand_context :: proc(found: ^Scan, path: []^ast.Node, binary: ^ast.Binary_Expr, node: ^ast.Node, at: int) -> ^sema.Type {
	other := binary.right if binary.left == node else binary.left
	#partial switch binary.op.kind {
	case .Cmp_And, .Cmp_Or:
		return context_type(found, path, at - 1)
	case .Shl, .Shr:
		return context_type(found, path, at - 1) if binary.left == node else nil
	case .In, .Not_In:
		if binary.left == node {
			if set, is_typed := typed(found, binary.right); is_typed {
				if base := sema.base_type(set); base != nil {
					#partial switch variant in base.variant {
					case sema.Bit_Set:
						return variant.element
					case sema.Map:
						return variant.key
					}
				}
			}
		}
		return hinted(found, node)
	case .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq, .Ellipsis, .Range_Half, .Range_Full:
		return typed(found, other) or_else nil
	}
	return typed(found, other) or_else context_type(found, path, at - 1)
}

@(private = "file")
index_context :: proc(found: ^Scan, index: ^ast.Index_Expr, node: ^ast.Node) -> ^sema.Type {
	if index.index != node {
		return nil
	}
	return key_type(typed(found, index.expr) or_else nil)
}

key_type :: proc(indexed: ^sema.Type) -> ^sema.Type {
	base := sema.base_type(indexed)
	if base == nil {
		return nil
	}
	#partial switch variant in base.variant {
	case sema.Map:
		return variant.key
	case sema.Enumerated_Array:
		return variant.index
	}
	return nil
}

@(private = "file")
argument_context :: proc(found: ^Scan, call: ^ast.Call_Expr, node: ^ast.Node) -> ^sema.Type {
	if call.expr == node {
		return nil
	}
	callee := ast.unparen_expr(call.expr)
	operand, is_known := sema.operand_between(found.session, found.file, callee.pos.offset, callee.end.offset)
	if is_known && operand.mode == .Type {
		converted := sema.type_between(found.session, found.file, call.pos.offset, call.end.offset)
		if base := sema.base_type(converted); base != nil {
			if basic, is_basic := base.variant.(sema.Basic); is_basic && basic.families & sema.NUMERIC != {} {
				return converted
			}
		}
		return nil
	}
	if is_pure_call(found, call) {
		for argument in call.args {
			if argument != node {
				if type, is_typed := typed(found, argument); is_typed {
					return type
				}
			}
		}
	}
	return hinted(found, node)
}

value_of_argument :: proc(argument: ^ast.Expr) -> ^ast.Expr {
	pair, is_pair := argument.derived.(^ast.Field_Value)
	return pair.value if is_pair else argument
}
