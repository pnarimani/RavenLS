package fill_fields

import "../../sema"

@(private)
Hidden :: struct {
	nil_, false_: bool,
}

@(private)
Zero :: struct {
	text:   string,
	member: ^sema.Symbol,
}

@(private)
zero_of :: proc(target: ^Target, field: ^sema.Symbol) -> Zero {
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
			if number, is_number := value.value.(i128); is_number && number == 0 && value.name != "_" {
				return {text = ".", member = value}
			}
		}
	}
	return {text = "{}"}
}

@(private = "file")
zero_of_basic :: proc(target: ^Target, basic: sema.Basic) -> string {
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
unless_hidden :: proc(target: ^Target, name: string) -> string {
	hidden, is_known := target.hidden.?
	if !is_known {
		hidden = find_hidden(target)
		target.hidden = hidden
	}
	is_hidden := hidden.nil_ if name == "nil" else hidden.false_
	return "{}" if is_hidden else name
}

@(private = "file")
find_hidden :: proc(target: ^Target) -> (hidden: Hidden) {
	for visible in sema.visible_names(target.session, target.file, target.literal.open.offset, context.temp_allocator) {
		if visible.origin != .Universe {
			hidden.nil_ ||= visible.symbol.name == "nil"
			hidden.false_ ||= visible.symbol.name == "false"
		}
	}
	return
}
