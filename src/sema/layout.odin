package sema

@(private = "file")
MAX_VECTOR_ALIGNMENT :: 16

@(private)
size_of_type :: proc(c: ^Program, type: ^Type, depth := 0) -> (size: i64, ok: bool) {
	size, _, ok = layout_of(c, type, depth)
	return
}

@(private)
align_of_type :: proc(c: ^Program, type: ^Type, depth := 0) -> (alignment: i64, ok: bool) {
	_, alignment, ok = layout_of(c, type, depth)
	return
}

@(private)
round_up :: proc(value, alignment: i64) -> i64 {
	return (value + alignment - 1) / alignment * alignment if alignment > 0 else value
}

layout_of :: proc(c: ^Program, type: ^Type, depth := 0) -> (size, alignment: i64, ok: bool) {
	base := base_type(type)
	if base == nil || depth > MAX_USING_DEPTH * 2 || is_generic(type) || !begin_step(c) {
		return
	}
	defer end_step(c)
	word := int_size(c)
	pointer := pointer_size(c)
	#partial switch &variant in base.variant {
	case Basic:
		switch variant.size {
		case 0:
			return
		case POINTER_SIZED:
			pointer_like := .Pointer in variant.families || .String in variant.families || variant.kind == .Uintptr
			bytes := pointer if pointer_like else word
			return bytes, bytes, true
		case TWO_POINTERS_SIZED:
			return 2 * word, word, true
		}
		bytes := i64(variant.size)
		if .Complex in variant.families {
			return bytes, bytes / 2, true
		}
		if .Quaternion in variant.families {
			return bytes, bytes / 4, true
		}
		return bytes, bytes, true
	case Pointer, Multi_Pointer, Procedure:
		return pointer, pointer, true
	case Soa_Pointer:
		return 2 * word, word, true
	case Slice:
		return 2 * word, word, true
	case Dynamic_Array:
		return 5 * word, word, true
	case Map:
		return 4 * word, word, true
	case Enum:
		return layout_of(c, variant.base, depth + 1)
	case Bit_Field:
		return layout_of(c, variant.backing, depth + 1)
	case Array:
		element_size, element_alignment := layout_of(c, variant.element, depth + 1) or_return
		total := element_size * variant.count
		if variant.is_simd {
			return total, clamp(total, 1, MAX_VECTOR_ALIGNMENT), true
		}
		return total, element_alignment, true
	case Fixed_Dynamic_Array:
		element_size, element_alignment := layout_of(c, variant.element, depth + 1) or_return
		alignment = max(element_alignment, word)
		return round_up(round_up(element_size * variant.capacity, word) + word, alignment), alignment, true
	case Enumerated_Array:
		element_size, element_alignment := layout_of(c, variant.element, depth + 1) or_return
		return element_size * enumerated_length(c, variant.index), element_alignment, true
	case Matrix:
		element_size, element_alignment := layout_of(c, variant.element, depth + 1) or_return
		stride := element_size * (variant.columns if variant.is_row_major else variant.rows)
		return element_size * variant.rows * variant.columns, clamp(stride & -stride, element_alignment, MAX_VECTOR_ALIGNMENT), true
	case Bit_Set:
		return layout_of(c, underlying_type_of_set(c, base), depth + 1)
	case Struct:
		return struct_layout(c, &variant, depth)
	case Union:
		return union_layout(c, &variant, depth)
	case Soa:
		return soa_layout(c, base, depth)
	}
	return
}

@(private)
enumerated_length :: proc(c: ^Program, index: ^Type) -> i64 {
	enumeration := variant_of(index, Enum)
	if enumeration == nil || len(enumeration.values) == 0 {
		return 0
	}
	lower, upper := max(i64), min(i64)
	for value in enumeration.values {
		resolve_symbol(c, value)
		number, _ := value.value.(i128)
		lower = min(lower, i64(number))
		upper = max(upper, i64(number))
	}
	return upper - lower + 1
}

@(private)
underlying_type_of_set :: proc(c: ^Program, type: ^Type) -> ^Type {
	set := variant_of(type, Bit_Set)
	if set == nil {
		return nil
	}
	if set.underlying != nil {
		return set.underlying
	}
	lower, upper := set.lower, set.upper
	if !set.is_range {
		lower, upper, _ = bounds_of_set(c, set)
	}
	bits := upper - lower + 1 if lower > 0 && upper - lower >= 0 && upper > 127 else upper + 1
	if set.is_range || bits > 128 {
		bits = upper - lower + 1
	}
	switch {
	case bits <= 8:
		return basic(.U8)
	case bits <= 16:
		return basic(.U16)
	case bits <= 32:
		return basic(.U32)
	case bits <= 64:
		return basic(.U64)
	}
	return basic(.U128)
}

@(private)
Placement :: struct {
	is_packed, is_raw_union: bool,
	least, most:             i64,
	offset, size, alignment: i64,
}

@(private)
placement_of :: proc(c: ^Program, record: ^Struct) -> Placement {
	placement := Placement {
		is_packed    = record.is_packed,
		is_raw_union = record.is_raw_union,
		alignment    = 1,
	}
	if record.node != nil {
		placement.least = constant_integer(check_value(c, record.scope, record.node.min_field_align)) if record.node.min_field_align != nil else 0
		placement.most = constant_integer(check_value(c, record.scope, record.node.max_field_align)) if record.node.max_field_align != nil else 0
	}
	return placement
}

@(private)
place_field :: proc(placement: ^Placement, size, natural_alignment: i64) -> (offset: i64) {
	alignment := max(natural_alignment, placement.least)
	if placement.most > 0 {
		alignment = min(alignment, placement.most)
	}
	if placement.is_packed {
		alignment = 1
	}
	placement.alignment = max(placement.alignment, alignment)
	offset = round_up(placement.offset, alignment)
	placement.size = max(placement.size, offset + size)
	if !placement.is_raw_union {
		placement.offset = offset + size
	}
	return
}

@(private = "file")
struct_layout :: proc(c: ^Program, record: ^Struct, depth: int) -> (size, alignment: i64, ok: bool) {
	placement := placement_of(c, record)
	for field in record.fields {
		field_size, field_alignment := layout_of(c, type_of_symbol(c, field), depth + 1) or_return
		place_field(&placement, field_size, field_alignment)
	}
	alignment = max(placement.alignment, explicit_alignment(c, record))
	return round_up(placement.size, alignment), alignment, true
}

@(private = "file")
soa_layout :: proc(c: ^Program, soa: ^Type, depth: int) -> (size, alignment: i64, ok: bool) {
	word := int_size(c)
	placement := Placement {
		alignment = 1,
	}
	for column in fields_of(c, soa) {
		column_size, column_alignment := layout_of(c, column.type, depth + 1) or_return
		place_field(&placement, column_size, column_alignment)
	}
	words_after_columns: int
	switch soa.variant.(Soa).kind {
	case .Fixed:
	case .Slice, .Fixed_Dynamic:
		words_after_columns = 1
	case .Dynamic:
		words_after_columns = 4
	}
	for _ in 0 ..< words_after_columns {
		place_field(&placement, word, word)
	}
	return round_up(placement.size, placement.alignment), placement.alignment, true
}

@(private)
explicit_alignment :: proc(c: ^Program, record: ^Struct) -> i64 {
	if record.node == nil || record.node.align == nil {
		return 0
	}
	return constant_integer(check_value(c, record.scope, record.node.align))
}

@(private = "file")
union_layout :: proc(c: ^Program, found: ^Union, depth: int) -> (size, alignment: i64, ok: bool) {
	alignment = 1
	variants := variants_of(c, found)
	for variant in variants {
		variant_size, variant_alignment := layout_of(c, variant, depth + 1) or_return
		size = max(size, variant_size)
		alignment = max(alignment, variant_alignment)
	}
	if found.node != nil && found.node.align != nil {
		alignment = max(alignment, constant_integer(check_value(c, found.scope, found.node.align)))
	}
	if len(variants) == 0 || len(variants) == 1 && is_pointer_like(variants[0]) {
		return size, alignment, true
	}
	return round_up(size + 1, alignment), alignment, true
}

@(private)
is_pointer_like :: proc(type: ^Type) -> bool {
	base := base_type(type)
	if base == nil {
		return false
	}
	#partial switch variant in base.variant {
	case Pointer, Multi_Pointer, Procedure:
		return true
	case Basic:
		return variant.kind == .Rawptr || variant.kind == .Cstring
	}
	return false
}

@(private)
offset_of_field :: proc(c: ^Program, type: ^Type, name: string, depth := 0) -> (offset: i64, ok: bool) {
	record := variant_of(type, Struct)
	if record == nil || depth > MAX_USING_DEPTH {
		return
	}
	placement := placement_of(c, record)
	for field in record.fields {
		field_type := type_of_symbol(c, field)
		size, alignment := layout_of(c, field_type) or_return
		offset = place_field(&placement, size, alignment)
		if field.name == name {
			return offset, true
		}
		if .Using in field.flags && !is(field_type, Pointer) {
			if inner, is_inside := offset_of_field(c, field_type, name, depth + 1); is_inside {
				return offset + inner, true
			}
		}
	}
	return 0, false
}
