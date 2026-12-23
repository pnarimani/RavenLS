package sema

import "core:odin/ast"
import "core:odin/tokenizer"

@(private)
bounds_of_set :: proc(c: ^Program, set: ^Bit_Set) -> (lower, upper: i64, is_bounded: bool) {
	if set.is_range {
		return set.lower, set.upper, true
	}
	enumeration := variant_of(set.element, Enum)
	if enumeration == nil || len(enumeration.values) == 0 {
		return
	}
	lower, upper = max(i64), min(i64)
	for value in enumeration.values {
		resolve_symbol(c, value)
		number := value.value.(i128) or_return
		lower = min(lower, i64(number))
		upper = max(upper, i64(number))
	}
	if set.underlying != nil {
		lower = min(lower, 0)
	}
	return lower, upper, true
}

@(private)
value_of_set_literal :: proc(c: ^Program, scope: ^Scope, node: ^ast.Comp_Lit, type: ^Type) -> Value {
	set := variant_of(type, Bit_Set)
	if set == nil {
		return nil
	}
	bits: i128
	for element in node.elems {
		item := check_value(c, scope, element, set.element)
		if item.mode != .Constant {
			return nil
		}
		bit, is_inside := bit_in_set(c, set, item.value)
		if !is_inside {
			return nil
		}
		bits |= bit
	}
	return bits
}

@(private)
bit_in_set :: proc(c: ^Program, set: ^Bit_Set, value: Value) -> (bit: i128, is_inside: bool) {
	number := value.(i128) or_return
	lower, upper := bounds_of_set(c, set) or_return
	position := number - i128(lower)
	if position < 0 || number > i128(upper) || position > 126 {
		return
	}
	return i128(1) << uint(position), true
}

@(private)
complement_of_set :: proc(c: ^Program, set: ^Bit_Set, bits: i128) -> Value {
	if !set.is_range {
		enumeration := variant_of(set.element, Enum)
		if enumeration == nil {
			return nil
		}
		everything: i128
		for value in enumeration.values {
			resolve_symbol(c, value)
			bit, is_inside := bit_in_set(c, set, value.value)
			if !is_inside {
				return nil
			}
			everything |= bit
		}
		return everything &~ bits
	}
	count := set.upper - set.lower + 1
	if count < 0 || count > 126 {
		return nil
	}
	return (i128(1) << uint(count) - 1) &~ bits
}

@(private)
fold_sets :: proc(kind: tokenizer.Token_Kind, a, b: i128) -> Value {
	#partial switch kind {
	case .Add, .Or:
		return a | b
	case .Sub, .And_Not:
		return a &~ b
	case .And:
		return a & b
	case .Xor:
		return a ~ b
	case .Cmp_Eq:
		return a == b
	case .Not_Eq:
		return a != b
	case .Lt_Eq:
		return a &~ b == 0
	case .Lt:
		return a &~ b == 0 && a != b
	case .Gt_Eq:
		return b &~ a == 0
	case .Gt:
		return b &~ a == 0 && a != b
	}
	return nil
}
