package sema

import "core:odin/ast"
import "core:slice"
import "core:strings"

@(private = "file")
is_hidden_field :: proc(name: string) -> bool {
	return name == "allocator" || name == "data" || name == "id" || name == "xyz"
}

@(private)
MAX_USING_DEPTH :: 16

@(private)
fields_of :: proc(c: ^Program, type: ^Type) -> []^Symbol {
	base := base_type(type)
	if base == nil {
		return nil
	}
	#partial switch &variant in base.variant {
	case Struct:
		return variant.fields
	case Bit_Field:
		return variant.fields
	case Soa:
		return soa_fields(c, &variant)
	}
	return nil
}

@(private = "file")
soa_fields :: proc(c: ^Program, soa: ^Soa) -> []^Symbol {
	if soa.has_fields {
		return soa.fields
	}
	previous := c.owner
	c.owner = soa.owner
	defer c.owner = previous
	fields := make([dynamic]^Symbol, 0, 8, c.owner.allocator)
	if array := variant_of(soa.element, Array); array != nil {
		for name, i in ([]string{"x", "y", "z", "w"}) {
			if i64(i) >= array.count {
				break
			}
			field := new(Symbol, c.owner.allocator)
			field^ = {name = name, kind = .Field, state = .Resolved, type = soa_column(c, soa, array.element)}
			append(&fields, field)
		}
	} else {
		for source in fields_of(c, soa.element) {
			field := new_clone(source^, c.owner.allocator)
			field.type = soa_column(c, soa, type_of_symbol(c, source))
			field.state = .Resolved
			field.flags -= {.Using}
			append(&fields, field)
		}
	}
	if !c.is_aborted {
		soa.fields = fields[:]
		soa.has_fields = true
	}
	return fields[:]
}

@(private = "file")
soa_column :: proc(c: ^Program, soa: ^Soa, element: ^Type) -> ^Type {
	switch soa.kind {
	case .Fixed, .Fixed_Dynamic:
		return create_type(c, Array{element = element, count = soa.count, generic_count = soa.generic_count})
	case .Slice, .Dynamic:
	}
	return create_type(c, Multi_Pointer{element})
}

@(private)
is_first_visit :: proc(visited: ^[dynamic]^Type, type: ^Type) -> bool {
	pointed := dereferenced(type)
	if slice.contains(visited[:], pointed) {
		return false
	}
	append(visited, pointed)
	return true
}

@(private)
find_field :: proc(c: ^Program, type: ^Type, name: string, depth := 0) -> ^Symbol {
	visited := make([dynamic]^Type, context.temp_allocator)
	return find_field_once(c, type, name, depth, &visited)
}

@(private = "file")
find_field_once :: proc(c: ^Program, type: ^Type, name: string, depth: int, visited: ^[dynamic]^Type) -> ^Symbol {
	if depth > MAX_USING_DEPTH || name == "" || name == "_" {
		return nil
	}
	fields := fields_of(c, dereferenced(type))
	for field in fields {
		if field.name == name {
			return field
		}
	}
	for field in fields {
		if .Using not_in field.flags {
			continue
		}
		if used := type_of_symbol(c, field); is_first_visit(visited, used) {
			if found := find_field_once(c, used, name, depth + 1, visited); found != nil {
				return found
			}
		}
	}
	return find_component(c, type, name) if depth > 0 else nil
}

@(private)
find_component :: proc(c: ^Program, type: ^Type, name: string) -> ^Symbol {
	component := swizzled_type(c, dereferenced(type), name)
	if component == nil || len(name) != 1 && !is_hidden_field(name) {
		return nil
	}
	if is(base_type(dereferenced(type)), Array) && len(name) != 1 {
		return nil
	}
	symbol := new(Symbol, c.owner.allocator)
	symbol^ = {name = clone_string(name, c.owner.allocator), kind = .Field, state = .Resolved, type = component}
	return symbol
}

@(private)
swizzled_type :: proc(c: ^Program, type: ^Type, name: string) -> ^Type {
	base := base_type(type)
	if base == nil || len(name) == 0 {
		return nil
	}
	#partial switch variant in base.variant {
	case Dynamic_Array, Map:
		return runtime_type(c, "Allocator") if name == "allocator" else nil
	case Array:
		if variant.generic_count == nil && variant.count > 4 && !variant.is_simd || len(name) > 4 {
			return nil
		}
		for letters in ([]string{"xyzw", "rgba"}) {
			matching := true
			for i in 0 ..< len(name) {
				position := strings.index_byte(letters, name[i])
				matching &&= position >= 0 && (variant.generic_count != nil || i64(position) < variant.count)
			}
			if matching {
				if len(name) == 1 {
					return variant.element
				}
				if i64(len(name)) == variant.count {
					return type
				}
				return array_of(c, variant.element, i64(len(name)))
			}
		}
	case Basic:
		if variant.kind == .Any {
			return basic(.Rawptr) if name == "data" else basic(.Typeid) if name == "id" else nil
		}
		if .Quaternion in variant.families && name == "xyz" {
			return array_of(c, component_float(variant.kind), 3)
		}
		if len(name) != 1 {
			return nil
		}
		if .Complex in variant.families && strings.index_byte("xyr", name[0]) >= 0 {
			return component_float(variant.kind)
		}
		if .Quaternion in variant.families && strings.index_byte("xyzw", name[0]) >= 0 {
			return component_float(variant.kind)
		}
	}
	return nil
}

@(private)
component_float :: proc(kind: Basic_Kind) -> ^Type {
	#partial switch kind {
	case .Complex32, .Quaternion64:
		return basic(.F16)
	case .Complex64, .Quaternion128:
		return basic(.F32)
	case .Complex128, .Quaternion256:
		return basic(.F64)
	case .Untyped_Complex, .Untyped_Quaternion:
		return basic(.Untyped_Float)
	}
	return nil
}

@(private)
find_used_member :: proc(c: ^Program, scope: ^Scope, used: Used_Members, name: string) -> ^Symbol {
	if used.symbol != nil {
		if used.symbol.state == .Resolving {
			return nil
		}
		return find_field(c, type_of_symbol(c, used.symbol), name)
	}
	operand := check_value(c, scope, used.expression)
	#partial switch operand.mode {
	case .Import:
		if operand.symbol.imported != nil {
			return find_package_symbol(c, operand.symbol.imported, name)
		}
	case .Type:
		return find_enum_value(operand.type, name)
	case .Variable, .Value:
		return find_field(c, operand.type, name)
	}
	return nil
}

@(private)
find_enum_value :: proc(type: ^Type, name: string) -> ^Symbol {
	enumeration := variant_of(enum_behind(type), Enum)
	if enumeration == nil {
		return nil
	}
	for value in enumeration.values {
		if value.name == name {
			return value
		}
	}
	return nil
}

@(private)
enum_behind :: proc(type: ^Type) -> ^Type {
	if set := variant_of(type, Bit_Set); set != nil {
		return set.element if is(set.element, Enum) else nil
	}
	return type if is(type, Enum) else nil
}

@(private)
operand_of_enum_value :: proc(c: ^Program, value: ^Symbol, type: ^Type) -> Operand {
	resolve_symbol(c, value)
	return {mode = .Constant, type = enum_behind(type) if enum_behind(type) != nil else value.type, value = value.value, symbol = value}
}

@(private)
check_implicit_selector :: proc(c: ^Program, scope: ^Scope, node: ^ast.Implicit_Selector_Expr, hint: ^Type) -> Operand {
	if node.field == nil || hint == nil {
		return INVALID
	}
	value := find_enum_value(hint, node.field.name)
	if value == nil {
		if found := variant_of(hint, Union); found != nil {
			for variant in variants_of(c, found) {
				value = find_enum_value(variant, node.field.name)
				if value != nil {
					break
				}
			}
		} else if array := variant_of(hint, Array); array != nil {
			value = find_enum_value(array.element, node.field.name)
		} else if enumerated := variant_of(hint, Enumerated_Array); enumerated != nil {
			value = find_enum_value(enumerated.element, node.field.name)
		}
	}
	if value == nil {
		return INVALID
	}
	operand := operand_of_enum_value(c, value, hint)
	record(c, scope, node.field, operand, hint)
	return operand
}

@(private)
check_selector :: proc(c: ^Program, scope: ^Scope, node: ^ast.Selector_Expr) -> Operand {
	left := check_value(c, scope, node.expr)
	if node.field == nil {
		return INVALID
	}
	operand := select_member(c, left, node.field.name)
	if operand.symbol == nil && node.op.kind == .Arrow_Right {
		if method := find_method(c, left.type, node.field.name); method != nil {
			operand = operand_of_symbol(c, method)
		}
	}
	record(c, scope, node.field, operand, nil)
	return constant_member(c, left, operand, node.field.name)
}

@(private)
select_member :: proc(c: ^Program, left: Operand, name: string) -> Operand {
	#partial switch left.mode {
	case .Import:
		if left.symbol == nil || left.symbol.imported == nil {
			return INVALID
		}
		is_documentation := is_intrinsics(c, left.symbol.imported)
		found := find_package_symbol(c, left.symbol.imported, name)
		if is_documentation {
			return operand_of_intrinsic(c, name, found)
		}
		if left.symbol.imported == builtin_package(c) {
			return operand_of_symbol(c, find_universal(c, name))
		}
		if found != nil && found.visibility != .Public && left.symbol.package_ != left.symbol.imported {
			return INVALID
		}
		return operand_of_symbol(c, found)
	case .Type:
		if value := find_enum_value(left.type, name); value != nil {
			return operand_of_enum_value(c, value, left.type)
		}
		if method := find_method(c, left.type, name); method != nil {
			return operand_of_symbol(c, method)
		}
		if field := find_field(c, left.type, name); field != nil {
			return {mode = .Value, type = type_of_symbol(c, field), symbol = field}
		}
		return INVALID
	case .Invalid, .Builtin, .Group, .No_Value, .Label:
		return INVALID
	}
	if field := find_field(c, left.type, name); field != nil {
		return {mode = .Variable, type = type_of_symbol(c, field), symbol = field}
	}
	if type := swizzled_type(c, dereferenced(left.type), name); type != nil {
		return {mode = .Variable, type = type, symbol = find_component(c, left.type, name)}
	}
	if method := find_method(c, left.type, name); method != nil {
		return operand_of_symbol(c, method)
	}
	return INVALID
}
