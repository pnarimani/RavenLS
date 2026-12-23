package signatures

import "../../lsp"
import "../../syntax"
import "../../text"
import "core:odin/ast"
import "core:strings"

@(private)
Label :: struct {
	text:       strings.Builder,
	parameters: [dynamic]lsp.Parameter_Information,
	units:      u32,
	is_open:    bool,
}

@(private)
begin_label :: proc(label: ^Label, name: string) {
	label.text = strings.builder_make()
	label.parameters = make([dynamic]lsp.Parameter_Information)
	add_text(label, name)
}

@(private)
add_text :: proc(label: ^Label, written: string) {
	strings.write_string(&label.text, written)
	label.units += text.length_in(written, .Utf16)
}

@(private)
add_separator :: proc(label: ^Label, index: int) {
	if index > 0 {
		add_text(label, ", ")
	}
}

@(private)
add_parameter :: proc(label: ^Label, parts: ..string) {
	start := label.units
	for part in parts {
		add_text(label, part)
	}
	append(&label.parameters, lsp.Parameter_Information{{start, label.units}})
}

@(private)
add_fields :: proc(label: ^Label, file: ^syntax.File, fields: ^ast.Field_List) -> []string {
	names := make([dynamic]string)
	if fields == nil {
		return nil
	}
	for field in fields.list {
		type, default_value := parts_of(file, field)
		label.is_open = strings.has_prefix(type, "..")
		for written in field.names {
			add_separator(label, len(names))
			name := file.text[written.pos.offset:written.end.offset]
			append(&names, strings.trim_prefix(name, "$"))
			switch {
			case default_value == "":
				add_parameter(label, name, ": " if type != "" else "", type)
			case type == "":
				add_parameter(label, name, " := ", default_value)
			case:
				add_parameter(label, name, ": ", type, " = ", default_value)
			}
		}
	}
	return names[:]
}

@(private = "file")
parts_of :: proc(file: ^syntax.File, field: ^ast.Field) -> (type, default_value: string) {
	if field.default_value != nil {
		default_value = file.text[field.default_value.pos.offset:field.default_value.end.offset]
	}
	if field.type == nil {
		return
	}
	#partial switch written in field.type.derived {
	case ^ast.Typeid_Type:
		if written.specialization == nil {
			return "typeid", default_value
		}
	case ^ast.Ellipsis:
		type = file.text[field.type.pos.offset:field.type.end.offset]
		return type if strings.has_prefix(type, "..") else strings.concatenate({"..", type}), default_value
	}
	return file.text[field.type.pos.offset:field.type.end.offset], default_value
}

@(private)
information :: proc(label: ^Label, active: int) -> lsp.Signature_Information {
	count := len(label.parameters)
	active := count - 1 if label.is_open && active >= count else active
	return {
		label = strings.to_string(label.text),
		parameters = label.parameters[:],
		active_parameter = active if active >= 0 && active < count else count,
	}
}

@(private)
opening_of :: proc(signature: string) -> int {
	start := 0
	if signature != "" && strings.trim_left_space(signature)[0] == '"' {
		quote := strings.index_byte(signature, '"')
		start = quote + 1 + strings.index_byte(signature[quote + 1:], '"') + 1
	}
	return start + max(strings.index_byte(signature[start:], '('), 0)
}

@(private)
active_name :: proc(elements: []^ast.Expr, source: string, offset: int, names: []string, argument := -1) -> int {
	index := argument
	if index < 0 {
		index = 0
		for element in elements {
			index += int(element.end.offset < offset && strings.index_byte(source[element.end.offset:offset], ',') >= 0)
		}
	}
	has_names := false
	for element, i in elements {
		pair := element.derived.(^ast.Field_Value) or_continue
		has_names = true
		if i != index {
			continue
		}
		written := source[pair.field.pos.offset:pair.field.end.offset]
		for name, position in names {
			if name == written {
				return position
			}
		}
		return -1
	}
	return -1 if has_names else index
}
