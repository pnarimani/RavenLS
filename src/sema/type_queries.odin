package sema

import "core:odin/ast"

@(private)
create_type :: proc(c: ^Program, variant: Type_Variant) -> ^Type {
	type := new(Type, c.owner.allocator)
	type.variant = variant
	if soa, is_soa := &type.variant.(Soa); is_soa {
		soa.owner = c.owner
	}
	return type
}

@(private)
pointer_to :: proc(c: ^Program, element: ^Type) -> ^Type {
	return create_type(c, Pointer{element})
}

@(private)
slice_of :: proc(c: ^Program, element: ^Type) -> ^Type {
	return create_type(c, Slice{element})
}

@(private)
array_of :: proc(c: ^Program, element: ^Type, count: i64) -> ^Type {
	return create_type(c, Array{element = element, count = count})
}

@(private)
tuple_of :: proc(c: ^Program, types: ..^Type) -> ^Type {
	copied := make([]^Type, len(types), c.owner.allocator)
	copy(copied, types)
	return create_type(c, Tuple{copied})
}

base_type :: proc(type: ^Type) -> ^Type {
	current := type
	for _ in 0 ..< MAX_DEPTH {
		if current == nil {
			return nil
		}
		#partial switch variant in current.variant {
		case Named:
			current = variant.base
		case Generic:
			if variant.specialization == nil {
				return current
			}
			current = variant.specialization
		case:
			return current
		}
	}
	return current
}

@(private)
core_type :: proc(type: ^Type) -> ^Type {
	current := type
	for _ in 0 ..< MAX_DEPTH {
		current = base_type(current)
		if current == nil {
			return nil
		}
		#partial switch variant in current.variant {
		case Enum:
			current = variant.base
		case Bit_Field:
			current = variant.backing
		case:
			return current
		}
	}
	return current
}

@(private)
variant_of :: proc(type: ^Type, $T: typeid) -> ^T {
	base := base_type(type)
	if base == nil {
		return nil
	}
	variant, _ := &base.variant.(T)
	return variant
}

@(private)
exact_variant :: proc(type: ^Type, $T: typeid) -> (variant: T, ok: bool) {
	if type == nil {
		return
	}
	variant, ok = type.variant.(T)
	return
}

@(private)
node_as :: proc(node: ^ast.Node, $T: typeid) -> (typed: T, ok: bool) {
	if node == nil {
		return
	}
	typed, ok = node.derived.(T)
	return
}

@(private)
is :: proc(type: ^Type, $T: typeid) -> bool {
	return variant_of(type, T) != nil
}

@(private)
families_of :: proc(type: ^Type) -> Families {
	found := core_type(type)
	if found == nil {
		return {}
	}
	found_basic, _ := found.variant.(Basic)
	return found_basic.families
}

@(private)
basic_kind_of :: proc(type: ^Type) -> Basic_Kind {
	if type == nil {
		return .Invalid
	}
	found, _ := type.variant.(Basic)
	return found.kind
}

@(private)
is_basic :: proc(type: ^Type, kind: Basic_Kind) -> bool {
	return basic_kind_of(base_type(type)) == kind && type != nil
}

@(private)
is_untyped :: proc(type: ^Type) -> bool {
	if type == nil {
		return false
	}
	found, _ := type.variant.(Basic)
	return .Untyped in found.families
}

@(private)
is_known :: proc(type: ^Type) -> bool {
	return type != nil && basic_kind_of(type) != .Invalid || type != nil && type.variant != nil && !is_basic_variant(type)
}

@(private = "file")
is_basic_variant :: proc(type: ^Type) -> bool {
	_, found := type.variant.(Basic)
	return found
}

@(private)
default_type :: proc(type: ^Type) -> ^Type {
	#partial switch basic_kind_of(type) {
	case .Untyped_Bool:
		return basic(.Bool)
	case .Untyped_Integer:
		return basic(.Int)
	case .Untyped_Float:
		return basic(.F64)
	case .Untyped_Complex:
		return basic(.Complex128)
	case .Untyped_Quaternion:
		return basic(.Quaternion256)
	case .Untyped_String:
		return basic(.String)
	case .Untyped_Rune:
		return basic(.Rune)
	}
	return type
}

@(private)
element_of :: proc(type: ^Type) -> ^Type {
	base := base_type(type)
	if base == nil {
		return nil
	}
	#partial switch variant in base.variant {
	case Pointer:
		return variant.element
	case Multi_Pointer:
		return variant.element
	case Soa_Pointer:
		return variant.element
	case Array:
		return variant.element
	case Enumerated_Array:
		return variant.element
	case Slice:
		return variant.element
	case Dynamic_Array:
		return variant.element
	case Fixed_Dynamic_Array:
		return variant.element
	case Soa:
		return variant.element
	case Matrix:
		return variant.element
	case Bit_Set:
		return variant.element
	}
	return nil
}

@(private)
dereferenced :: proc(type: ^Type) -> ^Type {
	base := base_type(type)
	if base == nil {
		return type
	}
	#partial switch variant in base.variant {
	case Pointer:
		return variant.element
	case Soa_Pointer:
		columns := variant_of(variant.element, Soa)
		return columns.element if columns != nil else variant.element
	}
	return type
}

@(private)
has_nil :: proc(type: ^Type) -> bool {
	base := base_type(type)
	if base == nil {
		return false
	}
	#partial switch variant in base.variant {
	case Basic:
		#partial switch variant.kind {
		case .Rawptr, .Any, .Cstring, .Cstring16, .Typeid:
			return true
		}
	case Pointer, Multi_Pointer, Soa_Pointer, Slice, Dynamic_Array, Map, Procedure, Enum, Bit_Set:
		return true
	case Union:
		return variant.kind != .no_nil
	case Soa:
		return variant.kind == .Slice || variant.kind == .Dynamic
	case Struct:
		return false
	}
	return false
}

@(private)
is_generic :: proc(type: ^Type, depth := 0) -> bool {
	if type == nil || depth > 16 {
		return false
	}
	#partial switch variant in type.variant {
	case Generic:
		return true
	case Named:
		for argument in variant.arguments {
			if is_generic(argument.type, depth + 1) {
				return true
			}
		}
		return false
	case Array:
		return variant.generic_count != nil || is_generic(variant.element, depth + 1)
	case Fixed_Dynamic_Array:
		return variant.generic_capacity != nil || is_generic(variant.element, depth + 1)
	case Soa:
		return variant.generic_count != nil || is_generic(variant.element, depth + 1)
	case Matrix:
		return variant.generic_rows != nil || variant.generic_columns != nil || is_generic(variant.element, depth + 1)
	case Map:
		return is_generic(variant.key, depth + 1) || is_generic(variant.value, depth + 1)
	case Enumerated_Array:
		return is_generic(variant.element, depth + 1) || is_generic(variant.index, depth + 1)
	case Procedure:
		return variant.is_generic
	case Tuple:
		for element in variant.types {
			if is_generic(element, depth + 1) {
				return true
			}
		}
		return false
	case Pointer:
		return is_generic(variant.element, depth + 1)
	case Multi_Pointer:
		return is_generic(variant.element, depth + 1)
	case Soa_Pointer:
		return is_generic(variant.element, depth + 1)
	case Slice:
		return is_generic(variant.element, depth + 1)
	case Dynamic_Array:
		return is_generic(variant.element, depth + 1)
	case Bit_Set:
		return is_generic(variant.element, depth + 1)
	}
	return false
}

@(private)
canonical_of :: proc(type: ^Type) -> ^Type {
	return type.canonical if type.canonical != nil else type
}

@(private)
aliased :: proc(c: ^Program, type: ^Type, alias: ^Symbol) -> ^Type {
	if type == nil {
		return nil
	}
	if named, is_named := type.variant.(Named); is_named && named.base == nil {
		return type
	}
	copied := create_type(c, type.variant)
	copied.canonical, copied.alias = canonical_of(type), alias
	return copied
}

@(private)
have_same_aliases :: proc(a, b: ^Type, depth := 0) -> bool {
	if a == b || a == nil || b == nil || depth > MAX_TEXT_DEPTH {
		return true
	}
	if a.alias != b.alias {
		return false
	}
	next := depth + 1
	#partial switch left in a.variant {
	case Named:
		right := b.variant.(Named) or_return
		for argument, i in left.arguments {
			if i < len(right.arguments) && !have_same_aliases(argument.type, right.arguments[i].type, next) {
				return false
			}
		}
	case Pointer:
		right := b.variant.(Pointer) or_return
		return have_same_aliases(left.element, right.element, next)
	case Multi_Pointer:
		right := b.variant.(Multi_Pointer) or_return
		return have_same_aliases(left.element, right.element, next)
	case Array:
		right := b.variant.(Array) or_return
		return have_same_aliases(left.element, right.element, next)
	case Slice:
		right := b.variant.(Slice) or_return
		return have_same_aliases(left.element, right.element, next)
	case Dynamic_Array:
		right := b.variant.(Dynamic_Array) or_return
		return have_same_aliases(left.element, right.element, next)
	case Map:
		right := b.variant.(Map) or_return
		return have_same_aliases(left.key, right.key, next) && have_same_aliases(left.value, right.value, next)
	}
	return true
}

@(private)
values_equal :: proc(c: ^Program, a, b: Value) -> bool {
	switch left in a {
	case bool:
		right, same := b.(bool)
		return same && left == right
	case i128:
		right, same := b.(i128)
		return same && left == right
	case f64:
		right, same := b.(f64)
		return same && left == right
	case string:
		right, same := b.(string)
		return same && left == right
	case ^Type:
		right, same := b.(^Type)
		return same && are_identical(c, left, right)
	case ^Compound:
		right, same := b.(^Compound)
		return same && (left == right || left != nil && right != nil && left.node == right.node)
	}
	return b == nil
}

are_identical :: proc(c: ^Program, a, b: ^Type, depth := 0) -> bool {
	if a == b {
		return true
	}
	if a == nil || b == nil || depth > 32 {
		return false
	}
	if a.canonical != nil || b.canonical != nil {
		return are_identical(c, canonical_of(a), canonical_of(b), depth)
	}
	next := depth + 1
	switch left in a.variant {
	case Basic:
		right, same := b.variant.(Basic)
		return same && left.kind == right.kind
	case Named:
		right, same := b.variant.(Named)
		if !same || left.origin == nil || left.origin != right.origin || len(left.arguments) != len(right.arguments) {
			return false
		}
		for argument, i in left.arguments {
			other := right.arguments[i]
			if (argument.value != nil || other.value != nil) && !values_equal(c, argument.value, other.value) {
				return false
			}
			if argument.value == nil && !are_identical(c, argument.type, other.type, next) {
				return false
			}
		}
		return len(left.arguments) > 0
	case Pointer:
		right, same := b.variant.(Pointer)
		return same && are_identical(c, left.element, right.element, next)
	case Multi_Pointer:
		right, same := b.variant.(Multi_Pointer)
		return same && are_identical(c, left.element, right.element, next)
	case Soa_Pointer:
		right, same := b.variant.(Soa_Pointer)
		return same && are_identical(c, left.element, right.element, next)
	case Array:
		right, same := b.variant.(Array)
		return same && left.count == right.count && left.is_simd == right.is_simd && are_identical(c, left.generic_count, right.generic_count, next) && are_identical(c, left.element, right.element, next)
	case Enumerated_Array:
		right, same := b.variant.(Enumerated_Array)
		return same && are_identical(c, left.index, right.index, next) && are_identical(c, left.element, right.element, next)
	case Slice:
		right, same := b.variant.(Slice)
		return same && are_identical(c, left.element, right.element, next)
	case Dynamic_Array:
		right, same := b.variant.(Dynamic_Array)
		return same && are_identical(c, left.element, right.element, next)
	case Fixed_Dynamic_Array:
		right, same := b.variant.(Fixed_Dynamic_Array)
		return same && left.capacity == right.capacity && are_identical(c, left.element, right.element, next)
	case Soa:
		right, same := b.variant.(Soa)
		return same && left.kind == right.kind && left.count == right.count && are_identical(c, left.element, right.element, next)
	case Map:
		right, same := b.variant.(Map)
		return same && are_identical(c, left.key, right.key, next) && are_identical(c, left.value, right.value, next)
	case Struct:
		right, same := b.variant.(Struct)
		return same && left.node == right.node && left.node != nil
	case Union:
		right, same := b.variant.(Union)
		return same && left.node == right.node && left.node != nil
	case Enum:
		right, same := b.variant.(Enum)
		return same && left.node == right.node
	case Bit_Field:
		right, same := b.variant.(Bit_Field)
		return same && left.node == right.node
	case Bit_Set:
		right, same := b.variant.(Bit_Set)
		if !same || left.is_range != right.is_range || left.lower != right.lower || left.upper != right.upper {
			return false
		}
		if (left.underlying == nil) != (right.underlying == nil) || left.underlying != nil && !are_identical(c, left.underlying, right.underlying, next) {
			return false
		}
		return left.is_range || are_identical(c, left.element, right.element, next)
	case Matrix:
		right, same := b.variant.(Matrix)
		return same && left.rows == right.rows && left.columns == right.columns && left.is_row_major == right.is_row_major && are_identical(c, left.element, right.element, next)
	case Tuple:
		right, same := b.variant.(Tuple)
		if !same || len(left.types) != len(right.types) {
			return false
		}
		for type, i in left.types {
			if !are_identical(c, type, right.types[i], next) {
				return false
			}
		}
		return true
	case Procedure:
		right, same := b.variant.(Procedure)
		if !same || left.convention != right.convention || left.is_variadic != right.is_variadic || left.is_diverging != right.is_diverging {
			return false
		}
		return are_symbols_identical(c, left.parameters, right.parameters, next) && are_symbols_identical(c, left.results, right.results, next)
	case Generic:
		right, same := b.variant.(Generic)
		return same && left.name == right.name && left.symbol == right.symbol
	}
	return false
}

@(private = "file")
are_symbols_identical :: proc(c: ^Program, a, b: []^Symbol, depth: int) -> bool {
	if len(a) != len(b) {
		return false
	}
	for symbol, i in a {
		if !are_identical(c, type_of_symbol(c, symbol), type_of_symbol(c, b[i]), depth) {
			return false
		}
	}
	return true
}
