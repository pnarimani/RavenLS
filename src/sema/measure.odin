package sema

Layout :: struct {
	size, alignment: i64,
}

Field_Layout :: struct {
	using layout: Layout,
	symbol:       ^Symbol,
	offset:       i64,
	bit_offset:   i64,
	bit_size:     i64,
}

layout_of_type :: proc(session: ^Session, type: ^Type) -> (layout: Layout, ok: bool) {
	layout.size, layout.alignment, ok = layout_of(program_of(session), type)
	return
}

layouts_of_fields :: proc(session: ^Session, type: ^Type, allocator := context.allocator) -> []Field_Layout {
	c := program_of(session)
	layouts := make([dynamic]Field_Layout, allocator)
	if record := variant_of(type, Struct); record != nil {
		placement := placement_of(c, record)
		for field in record.fields {
			size, alignment := layout_of(c, type_of_symbol(c, field)) or_break
			append(&layouts, Field_Layout{layout = {size, alignment}, symbol = field, offset = place_field(&placement, size, alignment)})
		}
	}
	return layouts[:]
}
