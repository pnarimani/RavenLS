package sema

import "core:odin/ast"

@(private)
check_compound_literal :: proc(c: ^Program, scope: ^Scope, node: ^ast.Comp_Lit, hint: ^Type) -> Operand {
	type := hint
	if node.type != nil {
		type = resolve_type(c, scope, node.type, node)
	}
	if type == nil {
		check_values(c, scope, node)
		return INVALID
	}
	check_elements(c, scope, node, type)
	if value := value_of_set_literal(c, scope, node, type); value != nil {
		return {mode = .Constant, type = type, value = value}
	}
	return {mode = .Value, type = type}
}

@(private = "file")
check_elements :: proc(c: ^Program, scope: ^Scope, node: ^ast.Comp_Lit, type: ^Type) {
	base := base_type(type)
	if base == nil {
		return
	}
	#partial switch variant in base.variant {
	case Struct, Bit_Field:
		check_fields(c, scope, node, type)
	case Union:
		variants := variants_of(c, &base.variant.(Union))
		if len(variants) == 1 && !is(variants[0], Union) {
			check_elements(c, scope, node, variants[0])
		}
	case Map:
		for element in node.elems {
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				check_value(c, scope, pair.field, variant.key)
				check_value(c, scope, pair.value, variant.value)
			}
		}
	case Enumerated_Array:
		check_items(c, scope, node, variant.element, variant.index)
	case Bit_Set:
		check_items(c, scope, node, variant.element, nil)
	case Basic:
		if variant.kind == .Any {
			for element in node.elems {
				pair, is_pair := element.derived.(^ast.Field_Value)
				check_value(c, scope, pair.value if is_pair else element)
			}
		}
	case:
		check_items(c, scope, node, element_of(base), nil)
	}
}

@(private = "file")
check_values :: proc(c: ^Program, scope: ^Scope, node: ^ast.Comp_Lit) {
	for item in node.elems {
		pair, is_pair := item.derived.(^ast.Field_Value)
		check_value(c, scope, pair.value if is_pair else item)
	}
}

@(private = "file")
check_items :: proc(c: ^Program, scope: ^Scope, node: ^ast.Comp_Lit, element, index: ^Type) {
	for item in node.elems {
		pair, is_pair := item.derived.(^ast.Field_Value)
		if !is_pair {
			check_value(c, scope, item, element)
			continue
		}
		if _, _, is_range := constant_range(c, scope, pair.field, index); !is_range {
			check_value(c, scope, pair.field, index)
		}
		check_value(c, scope, pair.value, element)
	}
}

@(private = "file")
check_fields :: proc(c: ^Program, scope: ^Scope, node: ^ast.Comp_Lit, type: ^Type) {
	fields := fields_of(c, type)
	for item, i in node.elems {
		pair, is_pair := item.derived.(^ast.Field_Value)
		if !is_pair {
			check_value(c, scope, item, type_of_symbol(c, fields[i]) if i < len(fields) else nil)
			continue
		}
		expected: ^Type
		if ident, is_ident := pair.field.derived.(^ast.Ident); is_ident {
			if field := find_field(c, type, ident.name); field != nil {
				expected = type_of_symbol(c, field)
				record(c, scope, ident, {mode = .Variable, type = expected, symbol = field}, nil)
			}
		}
		check_value(c, scope, pair.value, expected)
	}
}
