package invert_if

import "../../request"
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
negated_condition :: proc(ctx: ^request.Context, condition: ^ast.Expr) -> string {
	paren, is_paren := condition.derived.(^ast.Paren_Expr)
	if !is_paren {
		return negate(ctx, condition).text
	}
	inner := negate(ctx, paren.expr)
	if inner.precedence < UNARY && needs_its_parentheses(ctx, paren) {
		return in_parentheses_of(ctx, paren, inner.text)
	}
	return inner.text
}

@(private = "file")
negate :: proc(ctx: ^request.Context, expression: ^ast.Expr) -> Negation {
	code := ctx.file.text
	source := code[expression.pos.offset:expression.end.offset]
	#partial switch node in expression.derived {
	case ^ast.Paren_Expr:
		return negate(ctx, node.expr)
	case ^ast.Unary_Expr:
		if node.op.kind == .Not {
			paren, is_paren := node.expr.derived.(^ast.Paren_Expr)
			if !is_paren {
				return {code[node.expr.pos.offset:node.expr.end.offset], precedence_of(node.expr)}
			}
			if needs_its_parentheses(ctx, paren) || precedence_of(paren.expr) == UNARY {
				return {code[paren.pos.offset:paren.end.offset], UNARY}
			}
			return {code[paren.expr.pos.offset:paren.expr.end.offset], precedence_of(paren.expr)}
		}
	case ^ast.Ident:
		switch node.name {
		case "true":
			return {"false", UNARY}
		case "false":
			return {"true", UNARY}
		}
	case ^ast.Binary_Expr:
		#partial switch node.op.kind {
		case .Cmp_And:
			return join(ctx, node, "||", OR)
		case .Cmp_Or:
			return join(ctx, node, "&&", AND)
		case .Cmp_Eq:
			return {with_operator(ctx, node, "!="), COMPARISON}
		case .Not_Eq:
			return {with_operator(ctx, node, "=="), COMPARISON}
		case .In:
			operator := "not_in"
			return {with_operator(ctx, node, operator), ADDITION}
		case .Not_In:
			return {with_operator(ctx, node, "in"), ADDITION}
		case .Lt, .Gt, .Lt_Eq, .Gt_Eq:
			if is_totally_ordered(ctx, node.left, node.right) {
				return {with_operator(ctx, node, opposite_of(node.op.text)), COMPARISON}
			}
		}
	}
	if precedence_of(expression) == UNARY {
		return {strings.concatenate({"!", source}), UNARY}
	}
	return {strings.concatenate({"!(", source, ")"}), UNARY}
}

@(private = "file")
join :: proc(ctx: ^request.Context, node: ^ast.Binary_Expr, operator: string, precedence: int) -> Negation {
	code := ctx.file.text
	original := precedence_of(node)
	left := operand(ctx, node.left, precedence, original)
	right := operand(ctx, node.right, precedence, original + 1)
	between := code[node.left.end.offset:node.op.pos.offset]
	after := code[node.op.pos.offset + len(node.op.text):node.right.pos.offset]
	return {strings.concatenate({left, between, operator, after, right}), precedence}
}

@(private = "file")
operand :: proc(ctx: ^request.Context, expression: ^ast.Expr, precedence, original: int) -> string {
	inner := negate(ctx, expression)
	paren, is_paren := expression.derived.(^ast.Paren_Expr)
	needed := inner.precedence < precedence || inner.precedence == AND && precedence == OR
	if is_paren && inner.precedence < UNARY {
		needed ||= precedence_of(paren.expr) >= original || needs_its_parentheses(ctx, paren)
		if needed {
			return in_parentheses_of(ctx, paren, inner.text)
		}
	}
	if needed {
		return strings.concatenate({"(", inner.text, ")"})
	}
	return inner.text
}

@(private = "file")
needs_its_parentheses :: proc(ctx: ^request.Context, paren: ^ast.Paren_Expr) -> bool {
	return strings.index_any(ctx.file.text[paren.pos.offset:paren.end.offset], "{\n") >= 0
}

@(private = "file")
in_parentheses_of :: proc(ctx: ^request.Context, paren: ^ast.Paren_Expr, inner: string) -> string {
	code := ctx.file.text
	return strings.concatenate({code[paren.pos.offset:paren.expr.pos.offset], inner, code[paren.expr.end.offset:paren.end.offset]})
}

@(private = "file")
with_operator :: proc(ctx: ^request.Context, node: ^ast.Binary_Expr, operator: string) -> string {
	code := ctx.file.text
	before := code[node.left.pos.offset:node.op.pos.offset]
	after := code[node.op.pos.offset + len(node.op.text):node.right.end.offset]
	return strings.concatenate({before, operator, after})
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
	case ^ast.Call_Expr:
		return UNARY if node.inlining == .None else TERNARY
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
is_totally_ordered :: proc(ctx: ^request.Context, left, right: ^ast.Expr) -> bool {
	a, b := order_of(ctx, left), order_of(ctx, right)
	if a == .Partial || b == .Partial {
		return false
	}
	return a == .Total || b == .Total || a == .Untyped && b == .Untyped
}

@(private = "file")
order_of :: proc(ctx: ^request.Context, expression: ^ast.Expr) -> Order {
	type := sema.type_between(&ctx.resolver, ctx.file, expression.pos.offset, expression.end.offset)
	if type == nil {
		return .Unknown
	}
	if _, is_generic := type.variant.(sema.Generic); is_generic {
		return .Unknown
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
