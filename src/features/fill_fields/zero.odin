package fill_fields

import "../../sema"

@(private)
Zero :: struct {
	text:   string,
	member: ^sema.Symbol,
}

@(private)
zero_of :: proc(target: Target, field: ^sema.Symbol) -> Zero {
	base := sema.base_type(sema.type_of(target.session, field))
	if base == nil {
		return {text = "{}"}
	}
	#partial switch variant in base.variant {
	case sema.Basic:
		return {text = zero_of_basic(target, variant)}
	case sema.Pointer, sema.Multi_Pointer, sema.Slice, sema.Dynamic_Array, sema.Map, sema.Procedure:
		return {text = unless_hidden(target, "nil")}
	case sema.Union:
		return {text = "{}" if variant.kind == .no_nil else unless_hidden(target, "nil")}
	case sema.Enum:
		for value in variant.values {
			sema.type_of(target.session, value)
			if number, is_number := value.value.(i128); is_number && number == 0 {
				return {text = ".", member = value}
			}
		}
	}
	return {text = "{}"}
}

@(private = "file")
zero_of_basic :: proc(target: Target, basic: sema.Basic) -> string {
	switch {
	case .Boolean in basic.families:
		return unless_hidden(target, "false")
	case .String in basic.families:
		return `""`
	case .Pointer in basic.families || basic.kind == .Any || basic.kind == .Typeid:
		return unless_hidden(target, "nil")
	case basic.families & sema.NUMERIC != {}:
		return "0"
	}
	return "{}"
}

@(private = "file")
unless_hidden :: proc(target: Target, name: string) -> string {
	for visible in sema.visible_names(target.session, target.file, target.literal.open.offset, context.temp_allocator) {
		if visible.symbol.name == name && visible.origin != .Universe {
			return "{}"
		}
	}
	return name
}
