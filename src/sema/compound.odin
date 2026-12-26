package sema

import "core:odin/ast"
import "core:strings"

@(private)
constant_member :: proc(c: ^Program, left, member: Operand, name: string) -> Operand {
	compound, is_compound := left.value.(^Compound)
	if left.mode != .Constant || !is_compound || compound == nil {
		return member
	}
	value, is_known_value := constant_field(c, compound, left.type, name, 0)
	if !is_known_value {
		return member
	}
	return {mode = .Constant, type = member.type, value = value, symbol = member.symbol}
}

@(private)
constant_item :: proc(c: ^Program, array, index: Operand, element: ^Type) -> Operand {
	compound, is_compound := array.value.(^Compound)
	number, is_number := index.value.(i128)
	if array.mode == .Constant && is_compound && compound != nil && is_number {
		if value, is_known_value := constant_element(c, compound, array.type, i64(number)); is_known_value {
			return {mode = .Constant, type = element, value = value}
		}
	}
	return {mode = .Variable, type = element}
}

@(private = "file")
constant_field :: proc(c: ^Program, compound: ^Compound, type: ^Type, name: string, depth: int) -> (value: Value, ok: bool) {
	base := base_type(type)
	if base == nil || depth > MAX_USING_DEPTH {
		return
	}
	#partial switch variant in base.variant {
	case Array:
		index := component_index(name) or_return
		return constant_element(c, compound, type, index)
	case Struct:
		literal := literal_of(compound)
		if literal != nil {
			for element in literal.elems {
				pair := element.derived.(^ast.Field_Value) or_break
				if ident, is_ident := pair.field.derived.(^ast.Ident); is_ident && ident.name == name {
					field := find_field(c, type, name)
					if field == nil {
						return
					}
					return value_of_element(c, compound, pair.value, type_of_symbol(c, field))
				}
			}
		}
		for field, i in variant.fields {
			if field.name == name {
				return value_of_element(c, compound, positional_element(literal, i), type_of_symbol(c, field))
			}
		}
		for field, i in variant.fields {
			if .Using not_in field.flags {
				continue
			}
			used := type_of_symbol(c, field)
			if is(used, Pointer) || find_field(c, used, name) == nil {
				continue
			}
			held := value_of_element(c, compound, given_element(literal, field.name, i), used) or_return
			inner := held.(^Compound) or_return
			return constant_field(c, inner, used, name, depth + 1)
		}
	}
	return
}

@(private = "file")
constant_element :: proc(c: ^Program, compound: ^Compound, type: ^Type, index: i64) -> (value: Value, ok: bool) {
	base := base_type(type)
	if base == nil {
		return
	}
	element, index_type: ^Type
	position: i64
	#partial switch variant in base.variant {
	case Array:
		if variant.generic_count != nil || index < 0 || index >= variant.count {
			return
		}
		element = variant.element
	case Enumerated_Array:
		element, index_type = variant.element, variant.index
		position = lowest_value(c, variant.index)
	case:
		return
	}
	literal := literal_of(compound)
	if literal != nil {
		for item in literal.elems {
			pair, is_pair := item.derived.(^ast.Field_Value)
			if !is_pair {
				if position == index {
					return value_of_element(c, compound, item, element)
				}
				position += 1
				continue
			}
			lower, upper, is_range := constant_range(c, compound.scope, pair.field, index_type)
			if !is_range {
				key := check_value(c, compound.scope, pair.field, index_type)
				number := key.value.(i128) or_return
				lower, upper = i64(number), i64(number)
			}
			if lower <= index && index <= upper {
				return value_of_element(c, compound, pair.value, element)
			}
		}
	}
	return zero_value(c, compound.scope, element)
}

@(private = "file")
literal_of :: proc(compound: ^Compound) -> ^ast.Comp_Lit {
	if compound.node == nil {
		return nil
	}
	literal, _ := ast.unparen_expr(compound.node).derived.(^ast.Comp_Lit)
	return literal
}

@(private = "file")
positional_element :: proc(literal: ^ast.Comp_Lit, index: int) -> ^ast.Expr {
	if literal == nil || index >= len(literal.elems) {
		return nil
	}
	if _, is_pair := literal.elems[index].derived.(^ast.Field_Value); is_pair {
		return nil
	}
	return literal.elems[index]
}

@(private = "file")
given_element :: proc(literal: ^ast.Comp_Lit, name: string, index: int) -> ^ast.Expr {
	if literal != nil {
		for element in literal.elems {
			pair := element.derived.(^ast.Field_Value) or_break
			if ident, is_ident := pair.field.derived.(^ast.Ident); is_ident && ident.name == name {
				return pair.value
			}
		}
	}
	return positional_element(literal, index)
}

@(private = "file")
value_of_element :: proc(c: ^Program, compound: ^Compound, expression: ^ast.Expr, type: ^Type) -> (value: Value, ok: bool) {
	if expression == nil {
		return zero_value(c, compound.scope, type)
	}
	operand := check_value(c, compound.scope, expression, type)
	if operand.value != nil {
		return convert_constant(c, operand.value, type), true
	}
	if _, is_literal := ast.unparen_expr(expression).derived.(^ast.Comp_Lit); is_literal {
		return new_clone(Compound{expression, compound.scope}, c.owner.allocator), true
	}
	return
}

@(private = "file")
zero_value :: proc(c: ^Program, scope: ^Scope, type: ^Type) -> (value: Value, ok: bool) {
	base := base_type(type)
	if base == nil {
		return
	}
	#partial switch variant in base.variant {
	case Basic:
		switch {
		case .Pointer in variant.families:
		case .Boolean in variant.families:
			return false, true
		case .Float in variant.families:
			return f64(0), true
		case .String in variant.families:
			return "", true
		case variant.families & {.Integer, .Unsigned, .Rune} != {}:
			return i128(0), true
		}
	case Enum:
		return i128(0), true
	case Struct, Array, Enumerated_Array:
		return new_clone(Compound{nil, scope}, c.owner.allocator), true
	}
	return
}

@(private = "file")
lowest_value :: proc(c: ^Program, index: ^Type) -> (lowest: i64) {
	enumeration := variant_of(enum_behind(index), Enum)
	if enumeration == nil {
		return
	}
	for symbol, i in enumeration.values {
		resolve_symbol(c, symbol)
		number := i64(symbol.value.(i128) or_else 0)
		lowest = number if i == 0 else min(lowest, number)
	}
	return
}

@(private = "file")
component_index :: proc(name: string) -> (index: i64, ok: bool) {
	if len(name) != 1 {
		return
	}
	for letters in ([]string{"xyzw", "rgba"}) {
		if found := strings.index_byte(letters, name[0]); found >= 0 {
			return i64(found), true
		}
	}
	return
}
