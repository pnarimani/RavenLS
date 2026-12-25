package refactor

import "../syntax"
import "core:odin/ast"
import "core:odin/tokenizer"

@(private = "file")
LOWEST :: 1

@(private = "file")
UNARY :: 8

@(private = "file")
PRIMARY :: 9

level_of :: proc(node: ^ast.Node) -> int {
	#partial switch value in node.derived {
	case ^ast.Binary_Expr:
		return operator_level(value.op.kind)
	case ^ast.Ternary_If_Expr, ^ast.Ternary_When_Expr, ^ast.Or_Else_Expr, ^ast.Or_Return_Expr, ^ast.Or_Branch_Expr:
		return LOWEST
	case ^ast.Unary_Expr, ^ast.Type_Cast, ^ast.Auto_Cast:
		return UNARY
	}
	return PRIMARY
}

@(private = "file")
operator_level :: proc(kind: tokenizer.Token_Kind) -> int {
	#partial switch kind {
	case .Ellipsis, .Range_Half, .Range_Full:
		return 2
	case .Cmp_Or:
		return 3
	case .Cmp_And:
		return 4
	case .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq:
		return 5
	case .Mul, .Quo, .Mod, .Mod_Mod, .And, .And_Not, .Shl, .Shr:
		return 7
	}
	return 6
}

@(private = "file")
level_needed :: proc(parent, child: ^ast.Node) -> int {
	#partial switch value in parent.derived {
	case ^ast.Binary_Expr:
		level := operator_level(value.op.kind)
		return level if value.left == child else level + 1
	case ^ast.Ternary_If_Expr:
		if value.cond == child || value.op1.kind == .If && value.x == child {
			return LOWEST + 1
		}
	case ^ast.Ternary_When_Expr:
		if value.cond == child || value.x == child {
			return LOWEST + 1
		}
	case ^ast.Or_Else_Expr:
		if value.x == child {
			return LOWEST + 1
		}
	case ^ast.Unary_Expr, ^ast.Type_Cast, ^ast.Auto_Cast:
		return UNARY
	case ^ast.Selector_Expr:
		if value.expr == child {
			return PRIMARY
		}
	case ^ast.Index_Expr:
		if value.expr == child {
			return PRIMARY
		}
	case ^ast.Matrix_Index_Expr:
		if value.expr == child {
			return PRIMARY
		}
	case ^ast.Slice_Expr:
		if value.expr == child {
			return PRIMARY
		}
	case ^ast.Call_Expr:
		if value.expr == child {
			return PRIMARY
		}
	case ^ast.Type_Assertion:
		if value.expr == child {
			return PRIMARY
		}
	case ^ast.Or_Branch_Expr:
		if value.expr == child {
			return PRIMARY
		}
	case ^ast.Deref_Expr, ^ast.Or_Return_Expr, ^ast.Selector_Call_Expr:
		return PRIMARY
	}
	return LOWEST
}

needs_parentheses :: proc(code: string, path: []^ast.Node, value: ^ast.Node) -> bool {
	place := path[len(path) - 1]
	if len(path) > 1 && level_of(value) < level_needed(path[len(path) - 2], place) {
		return true
	}
	before, _ := syntax.extent_of(place)
	if sign := leading_sign(value); sign != 0 && before > 0 && before <= len(code) && code[before - 1] == sign {
		return true
	}
	return has_bare_braces(value) && is_in_header(path)
}

@(private = "file")
leading_sign :: proc(node: ^ast.Node) -> u8 {
	#partial switch value in node.derived {
	case ^ast.Unary_Expr:
		#partial switch value.op.kind {
		case .Add, .Sub, .And:
			return value.op.text[0]
		}
	case ^ast.Binary_Expr:
		return leading_sign(value.left)
	}
	return 0
}

@(private = "file")
has_bare_braces :: proc(node: ^ast.Node) -> bool {
	if node == nil {
		return false
	}
	#partial switch value in node.derived {
	case ^ast.Comp_Lit, ^ast.Proc_Lit:
		return true
	case ^ast.Binary_Expr:
		return has_bare_braces(value.left) || has_bare_braces(value.right)
	case ^ast.Unary_Expr:
		return has_bare_braces(value.expr)
	case ^ast.Selector_Expr:
		return has_bare_braces(value.expr)
	case ^ast.Index_Expr:
		return has_bare_braces(value.expr)
	case ^ast.Slice_Expr:
		return has_bare_braces(value.expr)
	case ^ast.Deref_Expr:
		return has_bare_braces(value.expr)
	case ^ast.Auto_Cast:
		return has_bare_braces(value.expr)
	case ^ast.Type_Cast:
		return has_bare_braces(value.type) || has_bare_braces(value.expr)
	case ^ast.Call_Expr:
		return has_bare_braces(value.expr)
	case ^ast.Ternary_If_Expr:
		return has_bare_braces(value.x) || has_bare_braces(value.cond) || has_bare_braces(value.y)
	case ^ast.Or_Else_Expr:
		return has_bare_braces(value.x) || has_bare_braces(value.y)
	}
	return false
}

is_in_header :: proc(path: []^ast.Node) -> bool {
	for i := len(path) - 1; i > 0; i -= 1 {
		child := path[i]
		#partial switch parent in path[i - 1].derived {
		case ^ast.Paren_Expr, ^ast.Comp_Lit, ^ast.Block_Stmt, ^ast.Case_Clause, ^ast.Proc_Lit:
			return false
		case ^ast.Call_Expr:
			if parent.expr != child {
				return false
			}
		case ^ast.Index_Expr:
			if parent.index == child {
				return false
			}
		case ^ast.If_Stmt:
			return parent.body != child && parent.else_stmt != child
		case ^ast.For_Stmt:
			return parent.body != child
		case ^ast.Range_Stmt:
			return parent.body != child
		case ^ast.Switch_Stmt:
			return parent.body != child
		case ^ast.Type_Switch_Stmt:
			return parent.body != child
		case ^ast.When_Stmt:
			return parent.cond == child
		}
	}
	return false
}
