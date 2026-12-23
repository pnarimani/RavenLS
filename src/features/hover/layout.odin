package hover

import "../../sema"
import "../../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:strings"

@(private = "file")
MAX_LISTED_FIELDS :: 32

@(private)
add_layout :: proc(sheet: ^Sheet, session: ^sema.Session, type: ^sema.Type) {
	layout, is_known := sema.layout_of_type(session, type)
	if !is_known {
		return
	}
	add_fact(sheet, "Size %s, alignment %d", byte_count(layout.size), layout.alignment)
	fields := sema.layouts_of_fields(session, type)
	if len(fields) == 0 {
		return
	}
	_, is_bit_field := sema.base_type(type).variant.(sema.Bit_Field)
	b := strings.builder_make()
	for field, i in fields[:min(len(fields), MAX_LISTED_FIELDS)] {
		strings.write_string(&b, ", " if i > 0 else "")
		if is_bit_field {
			fmt.sbprintf(&b, "`%s` %d to %d", field.symbol.name, field.bit_offset, field.bit_offset + field.bit_size - 1)
		} else {
			fmt.sbprintf(&b, "`%s` %d", field.symbol.name, field.offset)
		}
	}
	if len(fields) > MAX_LISTED_FIELDS {
		fmt.sbprintf(&b, " and %d more", len(fields) - MAX_LISTED_FIELDS)
	}
	add_fact(sheet, "%s: %s", "Bits" if is_bit_field else "Offsets", strings.to_string(b))
}

@(private)
add_place_of_field :: proc(sheet: ^Sheet, subject: ^Subject) {
	session := &subject.ctx.resolver
	owner := owner_of_field(subject)
	if owner == nil {
		return
	}
	for field in sema.layouts_of_fields(session, owner) {
		if field.symbol.name != subject.symbol.name {
			continue
		}
		name := sema.text_of_type(session, owner) if is_named(owner) else "an unnamed struct"
		if field.bit_size > 0 {
			add_fact(sheet, "Field of `%s`: %d %s, starting at bit %d", name, field.bit_size, "bit" if field.bit_size == 1 else "bits", field.bit_offset)
		} else {
			add_fact(sheet, "Field of `%s` at offset %d, size %s, alignment %d", name, field.offset, byte_count(field.size), field.alignment)
		}
		return
	}
}

@(private = "file")
byte_count :: proc(size: i64) -> string {
	return "1 byte" if size == 1 else fmt.aprintf("%d bytes", size)
}

@(private = "file")
is_named :: proc(type: ^sema.Type) -> bool {
	_, is_named_type := type.variant.(sema.Named)
	return is_named_type
}

@(private = "file")
owner_of_field :: proc(subject: ^Subject) -> ^sema.Type {
	session := &subject.ctx.resolver
	file := subject.ctx.file
	name := subject.symbol.name
	if exposure, is_exposed := sema.exposure_at(session, file, subject.offset); is_exposed {
		if len(exposure.path) > 0 {
			return without_pointer(sema.type_of(session, exposure.path[len(exposure.path) - 1]))
		}
		if exposure.variable != nil {
			return without_pointer(sema.type_of(session, exposure.variable))
		}
		return without_pointer(sema.type_between(session, file, exposure.expression.pos.offset, exposure.expression.end.offset))
	}
	if selector := selector_of(subject); selector != nil {
		left := sema.type_between(session, file, selector.expr.pos.offset, selector.expr.end.offset)
		if path := sema.path_to_member(session, left, name); len(path) > 0 {
			return without_pointer(sema.type_of(session, path[len(path) - 1]))
		}
		return without_pointer(left)
	}
	#reverse for node in subject.path {
		#partial switch parent in node.derived {
		case ^ast.Comp_Lit:
			return sema.type_between(session, file, parent.pos.offset, parent.end.offset)
		case ^ast.Struct_Type, ^ast.Bit_Field_Type:
			return type_declared_by(subject, node)
		}
	}
	return nil
}

@(private = "file")
type_declared_by :: proc(subject: ^Subject, record: ^ast.Node) -> ^sema.Type {
	session := &subject.ctx.resolver
	file := subject.ctx.file
	#reverse for node, i in subject.path {
		declaration, is_declaration := node.derived.(^ast.Value_Decl)
		if !is_declaration || i + 1 >= len(subject.path) {
			continue
		}
		for value, index in declaration.values {
			if value == record && !declaration.is_mutable && index < len(declaration.names) {
				start, _ := syntax.extent_of(declaration.names[index])
				return sema.type_of(session, sema.symbol_at(session, file, start))
			}
		}
		break
	}
	return sema.type_between(session, file, record.pos.offset, record.end.offset)
}

@(private = "file")
without_pointer :: proc(type: ^sema.Type) -> ^sema.Type {
	if base := sema.base_type(type); base != nil {
		if pointer, is_pointer := base.variant.(sema.Pointer); is_pointer {
			return pointer.element
		}
	}
	return type
}
