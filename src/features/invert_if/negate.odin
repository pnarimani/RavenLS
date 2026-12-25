package invert_if

import "../../sema"
import "core:odin/ast"
import "core:strings"

@(private = "file")
TERNARY :: 1

@(private = "file")
OR :: 3

@(private = "file")
AND :: 4

@(private = "file")
COMPARISON :: 5

@(private = "file")
ADDITION :: 6

@(private = "file")
PRODUCT :: 7

@(private = "file")
UNARY :: 8

@(private = "file")
Negation :: struct {
	text:       string,
	precedence: int,
}

@(private)
negated_condition :: proc(source: ^Source, condition: ^ast.Expr) -> string {
	paren, is_paren := condition.derived.(^ast.Paren_Expr)
	if !is_paren {
		return negate(source, condition).text
	}
	inner := negate(source, paren.expr)
	if inner.precedence < UNARY && needs_its_parentheses(source, paren) {
		return in_parentheses_of(source, paren, inner.text)
	}
	return inner.text
}

@(private = "file")
negate :: proc(source: ^Source, expression: ^ast.Expr) -> Negation {
	code := source.file.text
	written := code[start_of(code, expression):expression.end.offset]
	#partial switch node in expression.derived {
	case ^ast.Paren_Expr:
		return negate(source, node.expr)
	case ^ast.Unary_Expr:
		if node.op.kind == .Not {
			paren, is_paren := node.expr.derived.(^ast.Paren_Expr)
			if !is_paren {
				return {code[start_of(code, node.expr):node.expr.end.offset], precedence_of(node.expr)}
			}
			if needs_its_parentheses(source, paren) || precedence_of(paren.expr) == UNARY {
				return {code[paren.pos.offset:paren.end.offset], UNARY}
			}
			return {code[start_of(code, paren.expr):paren.expr.end.offset], precedence_of(paren.expr)}
		}
	case ^ast.Ident:
		switch node.name {
		case "true":
			return {"false", UNARY}
		case "false":
			return {"true", UNARY}
		}
	case ^ast.Binary_Expr:
		if operator, is_measure := operator_against_nothing(source, node); is_measure {
			return {with_operator(source, node, operator), COMPARISON}
		}
		#partial switch node.op.kind {
		case .Cmp_And:
			return join(source, node, "||", OR)
		case .Cmp_Or:
			return join(source, node, "&&", AND)
		case .Cmp_Eq:
			return {with_operator(source, node, "!="), COMPARISON}
		case .Not_Eq:
			return {with_operator(source, node, "=="), COMPARISON}
		case .In:
			operator := "not_in"
			return {with_operator(source, node, operator), ADDITION}
		case .Not_In:
			return {with_operator(source, node, "in"), ADDITION}
		case .Lt, .Gt, .Lt_Eq, .Gt_Eq:
			if is_totally_ordered(source, node.left, node.right) {
				return {with_operator(source, node, opposite_of(node.op.text)), COMPARISON}
			}
		}
	}
	if precedence_of(expression) == UNARY {
		return {strings.concatenate({"!", written}), UNARY}
	}
	return {strings.concatenate({"!(", written, ")"}), UNARY}
}

@(private = "file")
join :: proc(source: ^Source, node: ^ast.Binary_Expr, operator: string, precedence: int) -> Negation {
	code := source.file.text
	original := precedence_of(node)
	left := operand(source, node.left, precedence, original)
	right := operand(source, node.right, precedence, original + 1)
	between := code[node.left.end.offset:node.op.pos.offset]
	after := code[node.op.pos.offset + len(node.op.text):start_of(code, node.right)]
	return {strings.concatenate({left, between, operator, after, right}), precedence}
}

@(private = "file")
operand :: proc(source: ^Source, expression: ^ast.Expr, precedence, original: int) -> string {
	inner := negate(source, expression)
	paren, is_paren := expression.derived.(^ast.Paren_Expr)
	needed := inner.precedence < precedence || inner.precedence == AND && precedence == OR
	if is_paren && inner.precedence < UNARY {
		needed ||= precedence_of(paren.expr) >= original || needs_its_parentheses(source, paren)
		if needed {
			return in_parentheses_of(source, paren, inner.text)
		}
	}
	if needed {
		return strings.concatenate({"(", inner.text, ")"})
	}
	return inner.text
}

@(private = "file")
needs_its_parentheses :: proc(source: ^Source, paren: ^ast.Paren_Expr) -> bool {
	return strings.index_any(source.file.text[paren.pos.offset:paren.end.offset], "{\n") >= 0
}

@(private = "file")
in_parentheses_of :: proc(source: ^Source, paren: ^ast.Paren_Expr, inner: string) -> string {
	code := source.file.text
	return strings.concatenate({code[paren.pos.offset:start_of(code, paren.expr)], inner, code[paren.expr.end.offset:paren.end.offset]})
}

@(private = "file")
with_operator :: proc(source: ^Source, node: ^ast.Binary_Expr, operator: string) -> string {
	code := source.file.text
	before := code[start_of(code, node.left):node.op.pos.offset]
	after := code[node.op.pos.offset + len(node.op.text):node.right.end.offset]
	return strings.concatenate({before, operator, after})
}

@(private = "file")
operator_against_nothing :: proc(source: ^Source, node: ^ast.Binary_Expr) -> (operator: string, ok: bool) {
	is_nothing_right := is_zero(node.right) && is_never_negative(source, node.left)
	is_nothing_left := is_zero(node.left) && is_never_negative(source, node.right)
	#partial switch node.op.kind {
	case .Cmp_Eq:
		switch {
		case is_nothing_right:
			return ">", true
		case is_nothing_left:
			return "<", true
		}
	case .Gt:
		return "==", is_nothing_right
	case .Lt:
		return "==", is_nothing_left
	}
	return
}

@(private = "file")
is_zero :: proc(expression: ^ast.Expr) -> bool {
	literal, is_literal := ast.unparen_expr(expression).derived.(^ast.Basic_Lit)
	return is_literal && literal.tok.text == "0"
}

@(private = "file")
is_never_negative :: proc(source: ^Source, expression: ^ast.Expr) -> bool {
	if !source.is_built {
		return false
	}
	if call, is_call := ast.unparen_expr(expression).derived.(^ast.Call_Expr); is_call {
		if symbol := callee_symbol(source, call); symbol != nil && symbol.kind == .Builtin {
			return symbol.builtin == .Len || symbol.builtin == .Cap
		}
	}
	type := sema.type_between(source.session, source.file, expression.pos.offset, expression.end.offset)
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	basic, is_basic := base.variant.(sema.Basic)
	return is_basic && .Unsigned in basic.families && !is_declared_differently_elsewhere(source, expression, type)
}

@(private)
start_of :: proc(code: string, expression: ^ast.Expr) -> int {
	#partial switch node in expression.derived {
	case ^ast.Call_Expr:
		start := start_of(code, node.expr)
		if node.inlining == .None {
			return start
		}
		directive := strings.last_index_byte(code[:start], '#')
		return directive if directive >= 0 else start
	case ^ast.Binary_Expr:
		return start_of(code, node.left)
	case ^ast.Selector_Expr:
		if node.expr != nil {
			return start_of(code, node.expr)
		}
	case ^ast.Index_Expr:
		return start_of(code, node.expr)
	}
	return expression.pos.offset
}

@(private = "file")
opposite_of :: proc(operator: string) -> string {
	switch operator {
	case "<":
		return ">="
	case "<=":
		return ">"
	case ">":
		return "<="
	}
	return "<"
}

@(private = "file")
precedence_of :: proc(expression: ^ast.Expr) -> int {
	#partial switch node in expression.derived {
	case ^ast.Binary_Expr:
		#partial switch node.op.kind {
		case .Cmp_Or:
			return OR
		case .Cmp_And:
			return AND
		case .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq:
			return COMPARISON
		case .In, .Not_In, .Add, .Sub, .Or, .Xor:
			return ADDITION
		case .Range_Half, .Range_Full, .Ellipsis:
			return TERNARY
		}
		return PRODUCT
	case ^ast.Ternary_If_Expr, ^ast.Ternary_When_Expr, ^ast.Or_Else_Expr, ^ast.Or_Return_Expr, ^ast.Or_Branch_Expr, ^ast.Tag_Expr:
		return TERNARY
	}
	return UNARY
}

@(private = "file")
Order :: enum {
	Unknown,
	Partial,
	Total,
	Untyped,
}

@(private = "file")
is_totally_ordered :: proc(source: ^Source, left, right: ^ast.Expr) -> bool {
	a, b := order_of(source, left), order_of(source, right)
	if a == .Partial || b == .Partial {
		return false
	}
	return a == .Total || b == .Total || a == .Untyped && b == .Untyped
}

@(private = "file")
order_of :: proc(source: ^Source, expression: ^ast.Expr) -> Order {
	if !source.is_built {
		return .Unknown
	}
	type := sema.type_between(source.session, source.file, expression.pos.offset, expression.end.offset)
	if type == nil {
		return .Unknown
	}
	if _, is_generic := type.variant.(sema.Generic); is_generic {
		return .Unknown
	}
	if is_declared_differently_elsewhere(source, expression, type) {
		return .Partial
	}
	base := sema.base_type(type)
	if base == nil {
		return .Unknown
	}
	#partial switch variant in base.variant {
	case sema.Basic:
		switch {
		case variant.kind == .Invalid:
			return .Unknown
		case variant.families & {.Float, .Complex, .Quaternion} != {}:
			return .Partial
		case variant.families & {.Integer, .Rune, .String, .Pointer} == {}:
			return .Partial
		}
		return .Untyped if .Untyped in variant.families else .Total
	case sema.Pointer, sema.Multi_Pointer, sema.Enum:
		return .Total
	case sema.Generic:
		return .Unknown
	}
	return .Partial
}
