package refactor

import "../sema"
import "../syntax"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:slice"

folds_when_constant :: proc(session: ^sema.Session, file: ^syntax.File, path: []^ast.Node, constant: sema.Value = nil, also: []^ast.Node = nil) -> bool {
	for i := len(path) - 1; i > 0; i -= 1 {
		node := path[i]
		#partial switch parent in path[i - 1].derived {
		case ^ast.Paren_Expr, ^ast.Field_Value:
		case ^ast.Unary_Expr:
			if parent.op.kind != .Not {
				return parent.op.kind != .And
			}
		case ^ast.Binary_Expr:
			other := parent.right if parent.left == node else parent.left
			#partial switch parent.op.kind {
			case .Cmp_And, .Cmp_Or:
				if !is_folded(session, file, other, also) {
					return false
				}
			case .Ellipsis, .Range_Half, .Range_Full:
				return false
			case:
				return is_folded(session, file, other, also)
			}
		case ^ast.Ternary_If_Expr:
			if !are_folded(session, file, []^ast.Expr{parent.x, parent.cond, parent.y}, node, also) {
				return false
			}
		case ^ast.Ternary_When_Expr:
			if !are_folded(session, file, []^ast.Expr{parent.x, parent.cond, parent.y}, node, also) {
				return false
			}
		case ^ast.Type_Cast:
			if parent.tok.kind == .Transmute || !keeps_value(session, file, parent, constant) {
				return true
			}
		case ^ast.Auto_Cast, ^ast.Type_Assertion:
			return true
		case ^ast.Call_Expr:
			if parent.expr == node {
				return false
			}
			switch {
			case is_conversion(session, file, parent):
				if !keeps_value(session, file, parent, constant) {
					return true
				}
			case is_computed_from_arguments(session, file, parent):
				return are_folded(session, file, parent.args, node, also)
			case:
				return false
			}
		case ^ast.Index_Expr:
			return parent.expr == node && !is_folded(session, file, parent.index, also)
		case ^ast.Assign_Stmt:
			if i < 2 {
				return false
			}
			_, is_switched := path[i - 2].derived.(^ast.Type_Switch_Stmt)
			return is_switched
		case ^ast.Case_Clause:
			for value in parent.list {
				if cast(^ast.Node)value == node {
					return true
				}
			}
			return false
		case:
			return false
		}
	}
	return false
}

compute_around :: proc(session: ^sema.Session, file: ^syntax.File, path: []^ast.Node, constant: sema.Value, type: ^sema.Type, default_name: string, also: []^ast.Node) -> (result: sema.Value, at: int, is_same: bool) {
	result = constant
	type, default_name := type, default_name
	for at = len(path) - 1; at > 0; at -= 1 {
		node := path[at]
		#partial switch parent in path[at - 1].derived {
		case ^ast.Paren_Expr:
		case ^ast.Call_Expr:
			if parent.expr == node || !is_conversion(session, file, parent) || !keeps_value(session, file, parent, result) {
				return result, at, true
			}
			type = sema.type_of_expression(session, file, parent)
			default_name = sema.text_of_type(session, type, context.temp_allocator)
		case ^ast.Unary_Expr:
			result = negated(parent.op.kind, result) or_return
			fits(type, result) or_return
		case ^ast.Binary_Expr:
			is_left := parent.left == node
			other := parent.right if is_left else parent.left
			if is_range_operator(parent.op.kind) {
				return result, at, true
			}
			value := constant
			if !slice.contains(also, cast(^ast.Node)other) {
				operand, ok := sema.operand_of_expression(session, file, other)
				if !ok || operand.mode != .Constant {
					return result, at, true
				}
				is_alike := is_alike_operand(session, file, other, type, default_name)
				is_alike or_return
				value = operand.value
			}
			left, right := result, value
			if !is_left {
				left, right = value, result
			}
			is_logical := parent.op.kind == .Cmp_And || parent.op.kind == .Cmp_Or
			is_comparison := sema.is_comparison(parent.op.kind)
			if !is_logical && !is_comparison {
				fits(type, left) or_return
				fits(type, right) or_return
			}
			result = evaluate(parent.op.kind, left, right, type) or_return
			if !is_logical && !is_comparison {
				fits(type, result) or_return
			}
		case:
			return result, at, true
		}
	}
	return result, at, true
}

compile_problem :: proc(session: ^sema.Session, file: ^syntax.File, expression: ^ast.Expr) -> (problem: string) {
	Walk :: struct {
		session: ^sema.Session,
		file:    ^syntax.File,
		problem: string,
	}
	walk := Walk{session = session, file = file}
	visitor := ast.Visitor {
		data = &walk,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			walk := (^Walk)(visitor.data)
			if node == nil || walk.problem != "" {
				return nil
			}
			walk.problem = node_problem(walk.session, walk.file, node)
			return visitor
		},
	}
	ast.walk(&visitor, expression)
	return walk.problem
}

@(private = "file")
node_problem :: proc(session: ^sema.Session, file: ^syntax.File, node: ^ast.Node) -> string {
	OVERFLOW :: "a constant would not fit its type"
	#partial switch value in node.derived {
	case ^ast.Binary_Expr:
		#partial switch value.op.kind {
		case .Quo, .Mod, .Mod_Mod:
			if divisor, known := constant_of(session, file, value.right); known {
				if number, is_number := sema.as_float(divisor); is_number && number == 0 {
					return "a division by zero would be written"
				}
			}
		}
		if !sema.is_comparison(value.op.kind) && !is_range_operator(value.op.kind) {
			if result, known := constant_of(session, file, value); known && !is_held_by(session, file, value, result) {
				return OVERFLOW
			}
		}
	case ^ast.Unary_Expr:
		if value.op.kind == .Sub {
			if result, known := constant_of(session, file, value); known && !is_held_by(session, file, value, result) {
				return OVERFLOW
			}
		}
	case ^ast.Call_Expr:
		if is_conversion(session, file, value) {
			if result, known := constant_of(session, file, value.args[0]); known && !is_held_by(session, file, value, result) {
				return OVERFLOW
			}
		}
	case ^ast.Type_Cast:
		if value.tok.kind != .Transmute {
			if result, known := constant_of(session, file, value.expr); known && !is_held_by(session, file, value, result) {
				return OVERFLOW
			}
		}
	case ^ast.Index_Expr:
		if index, known := constant_of(session, file, value.index); known {
			number := index.(i128) or_break
			count := sequence_length(session, file, value.expr) or_break
			if number < 0 || count >= 0 && number >= count {
				return "a constant index would be out of range"
			}
		}
	case ^ast.Slice_Expr:
		return slice_problem(session, file, value)
	}
	return ""
}

@(private = "file")
slice_problem :: proc(session: ^sema.Session, file: ^syntax.File, sliced: ^ast.Slice_Expr) -> string {
	OUT_OF_RANGE :: "a constant slice bound would be out of range"
	type := sema.base_type(sema.type_of_expression(session, file, sliced.expr))
	takes_negative := false
	if type != nil {
		_, takes_negative = type.variant.(sema.Multi_Pointer)
	}
	count, is_sequence := sequence_length(session, file, sliced.expr)
	lowest: i128
	has_lowest: bool
	for bound, i in ([]^ast.Expr{sliced.low, sliced.high}) {
		if bound == nil {
			continue
		}
		result := constant_of(session, file, bound) or_continue
		number := result.(i128) or_continue
		if number < 0 && !takes_negative || is_sequence && count >= 0 && number > count || has_lowest && lowest > number {
			return OUT_OF_RANGE
		}
		if i == 0 {
			lowest, has_lowest = number, true
		}
	}
	return ""
}

@(private = "file")
constant_of :: proc(session: ^sema.Session, file: ^syntax.File, node: ^ast.Expr) -> (result: sema.Value, known: bool) {
	#partial switch value in node.derived {
	case ^ast.Paren_Expr:
		return constant_of(session, file, value.expr)
	case ^ast.Unary_Expr:
		inner := constant_of(session, file, value.expr) or_return
		return negated(value.op.kind, inner)
	case ^ast.Binary_Expr:
		if is_range_operator(value.op.kind) {
			return
		}
		left := constant_of(session, file, value.left) or_return
		right := constant_of(session, file, value.right) or_return
		return evaluate(value.op.kind, left, right, sema.type_of_expression(session, file, value))
	}
	operand := sema.operand_of_expression(session, file, node) or_return
	if operand.mode != .Constant || operand.value == nil {
		return
	}
	return operand.value, true
}

@(private = "file")
is_held_by :: proc(session: ^sema.Session, file: ^syntax.File, node: ^ast.Expr, result: sema.Value) -> bool {
	lowest, highest, is_limited := integer_limits(sema.type_of_expression(session, file, node))
	if !is_limited {
		return true
	}
	#partial switch number in result {
	case i128:
		return lowest <= number && number <= highest
	case f64:
		return f64(lowest) <= number && number <= f64(highest) && number == f64(i128(number))
	}
	return true
}

@(private = "file")
sequence_length :: proc(session: ^sema.Session, file: ^syntax.File, indexed: ^ast.Expr) -> (count: i128, ok: bool) {
	type := sema.base_type(sema.type_of_expression(session, file, indexed))
	if type != nil {
		if pointer, is_pointer := type.variant.(sema.Pointer); is_pointer {
			type = sema.base_type(pointer.element)
		}
	}
	if type != nil {
		#partial switch variant in type.variant {
		case sema.Array:
			return i128(variant.count), true
		case sema.Slice, sema.Dynamic_Array:
			return -1, true
		case sema.Map:
			return
		}
	}
	if constant, known := constant_of(session, file, indexed); known {
		if text, is_string := constant.(string); is_string {
			return i128(len(text)), true
		}
	}
	return
}

@(private = "file")
is_alike_operand :: proc(session: ^sema.Session, file: ^syntax.File, other: ^ast.Expr, type: ^sema.Type, default_name: string) -> bool {
	name, is_dependent := dependence(session, file, other)
	if is_dependent && name != "" {
		return rank_of(name) <= rank_of(default_name) || is_float(type)
	}
	own := sema.type_of_expression(session, file, other)
	return own != nil && sema.text_of_type(session, own, context.temp_allocator) == sema.text_of_type(session, type, context.temp_allocator)
}

@(private = "file")
is_float :: proc(type: ^sema.Type) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	basic := base.variant.(sema.Basic) or_return
	return .Float in basic.families && .Untyped not_in basic.families
}

@(private = "file")
negated :: proc(operator: tokenizer.Token_Kind, value: sema.Value) -> (result: sema.Value, ok: bool) {
	#partial switch operator {
	case .Add:
		return value, true
	case .Sub:
		#partial switch number in value {
		case i128:
			return -number, true
		case f64:
			return -number, true
		}
	case .Not:
		boolean := value.(bool) or_return
		return !boolean, true
	}
	return nil, false
}

@(private = "file")
fits :: proc(type: ^sema.Type, value: sema.Value) -> bool {
	base := sema.base_type(type)
	if base == nil {
		return false
	}
	basic := base.variant.(sema.Basic) or_return
	#partial switch number in value {
	case i128:
		if lowest, highest, is_limited := integer_limits(base); is_limited {
			return lowest <= number && number <= highest
		}
		return .Float in basic.families && abs(number) <= exact_integers(basic)
	case f64:
		return .Float in basic.families && abs(number) <= highest_float(basic)
	case bool:
		return true
	}
	return false
}

@(private = "file")
highest_float :: proc(basic: sema.Basic) -> f64 {
	switch basic.size {
	case 2:
		return f64(max(f16))
	case 4:
		return f64(max(f32))
	}
	return max(f64)
}

@(private = "file")
evaluate :: proc(operator: tokenizer.Token_Kind, left, right: sema.Value, type: ^sema.Type) -> (result: sema.Value, ok: bool) {
	operator := operator
	#partial switch operator {
	case .Cmp_And:
		operator = .And
	case .Cmp_Or:
		operator = .Or
	case .Quo:
		if number, is_number := sema.as_float(right); is_number && number == 0 {
			return
		}
	}
	a, is_first_integer := left.(i128)
	b, is_second_integer := right.(i128)
	if is_first_integer && is_second_integer && !stays_exact(operator, a, b) {
		return
	}
	result = sema.fold_binary(operator, left, right, type)
	return result, result != nil
}

@(private = "file")
stays_exact :: proc(operator: tokenizer.Token_Kind, a, b: i128) -> bool {
	LIMIT :: i128(1) << 64
	if abs(a) > LIMIT || abs(b) > LIMIT {
		return false
	}
	#partial switch operator {
	case .Mul:
		return abs(a) < 1 << 62 && abs(b) < 1 << 62
	case .Shl:
		return b >= 0 && b < 63
	case .Shr:
		return b >= 0 && b < 128
	}
	return true
}

is_computed_from_arguments :: proc(session: ^sema.Session, file: ^syntax.File, call: ^ast.Call_Expr) -> bool {
	operand, ok := sema.operand_of_expression(session, file, ast.unparen_expr(call.expr))
	if !ok || operand.mode != .Builtin || operand.symbol == nil {
		return false
	}
	switch operand.symbol.name {
	case "len", "cap", "min", "max", "abs", "clamp", "complex", "quaternion", "real", "imag", "jmag", "kmag", "conj":
		return true
	}
	return false
}

@(private = "file")
is_conversion :: proc(session: ^sema.Session, file: ^syntax.File, call: ^ast.Call_Expr) -> bool {
	operand, ok := sema.operand_of_expression(session, file, ast.unparen_expr(call.expr))
	return ok && operand.mode == .Type && len(call.args) == 1
}

@(private = "file")
keeps_value :: proc(session: ^sema.Session, file: ^syntax.File, conversion: ^ast.Node, constant: sema.Value) -> bool {
	if constant == nil {
		return true
	}
	base := sema.base_type(sema.type_of_expression(session, file, conversion))
	if base == nil {
		return false
	}
	basic := base.variant.(sema.Basic) or_return
	#partial switch value in constant {
	case i128:
		if lowest, highest, is_limited := integer_limits(base); is_limited {
			return lowest <= value && value <= highest
		}
		return .Float in basic.families && abs(value) <= exact_integers(basic)
	case f64:
		return .Float in basic.families && abs(value) <= highest_float(basic)
	case string:
		return .String in basic.families
	case bool:
		return .Boolean in basic.families
	}
	return false
}

@(private = "file")
exact_integers :: proc(basic: sema.Basic) -> i128 {
	switch basic.size {
	case 2:
		return 1 << 11
	case 4:
		return 1 << 24
	}
	return 1 << 53
}

@(private = "file")
integer_limits :: proc(type: ^sema.Type) -> (lowest, highest: i128, ok: bool) {
	base := sema.base_type(type)
	if base == nil {
		return
	}
	basic := base.variant.(sema.Basic) or_return
	if basic.size > 8 || !is_integer_name(basic.name) {
		return
	}
	bits := uint(basic.size * 8) if basic.size > 0 else 32
	if basic.name[0] == 'u' || basic.name == "byte" {
		return 0, i128(1) << bits - 1, true
	}
	return -(i128(1) << (bits - 1)), i128(1) << (bits - 1) - 1, true
}

@(private = "file")
is_integer_name :: proc(name: string) -> bool {
	switch name {
	case "byte", "rune", "int", "uint", "uintptr", "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64":
		return true
	}
	return false
}

@(private = "file")
is_folded :: proc(session: ^sema.Session, file: ^syntax.File, node: ^ast.Node, also: []^ast.Node) -> bool {
	if slice.contains(also, node) {
		return true
	}
	#partial switch value in node.derived {
	case ^ast.Paren_Expr:
		return is_folded(session, file, value.expr, also)
	}
	if operand, ok := sema.operand_of_expression(session, file, node); ok && (operand.mode == .Constant || operand.mode == .Type) {
		return true
	}
	if len(also) == 0 {
		return false
	}
	#partial switch value in node.derived {
	case ^ast.Unary_Expr:
		return value.op.kind != .And && is_folded(session, file, value.expr, also)
	case ^ast.Binary_Expr:
		return is_folded(session, file, value.left, also) && is_folded(session, file, value.right, also)
	case ^ast.Type_Cast:
		return is_folded(session, file, value.expr, also)
	case ^ast.Call_Expr:
		if is_conversion(session, file, value) || is_computed_from_arguments(session, file, value) {
			return are_folded(session, file, value.args, nil, also)
		}
	}
	return false
}

@(private = "file")
are_folded :: proc(session: ^sema.Session, file: ^syntax.File, nodes: []$T, except: ^ast.Node, also: []^ast.Node) -> bool {
	for node in nodes {
		if cast(^ast.Node)node != except && !is_folded(session, file, node, also) {
			return false
		}
	}
	return true
}
