package rename

import "../../refactor"
import "../../sema"
import "../../syntax"
import "../../usages"
import "base:runtime"
import "core:fmt"
import "core:odin/ast"
import "core:os"
import "core:strconv"
import "core:strings"

@(private = "file")
MAX_TYPE_DEPTH :: 8

@(private = "file")
Shape :: struct {
	layout:    string,
	alignment: i128,
	types:     []string,
}

@(private)
check_identical_structs :: proc(plan: ^Plan) {
	search, subject := plan.search, plan.subject
	declared := subject.declarations[0]
	file := usages.file_at(search, declared.path)
	session := usages.session_for(search, file)
	own, _ := sema.occurrence_at(session, file, declared.offset)
	structure := anonymous_struct_around(own.path)
	if structure == nil {
		return
	}
	shape := shape_of(search, session, file, structure)
	for path in usages.candidates(search, subject, subject.name) {
		if refactor.is_cancelled(plan) {
			return
		}
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		other := usages.file_at(search, path)
		if other == nil {
			continue
		}
		other_session := usages.session_for(search, other)
		for found in sema.occurrences_of(other_session, other, subject.name, context.temp_allocator) {
			if refactor.is_planned(plan, path, found.start) {
				continue
			}
			if candidate := anonymous_struct_around(found.path); candidate != nil && can_be_identical(shape, shape_of(search, other_session, other, candidate)) {
				refactor.refuse(plan, fmt.aprintf("the struct in %s would no longer be the same type", refactor.place_of(search, other, found.start)))
				return
			}
		}
		usages.trim(search, other)
	}
}

@(private = "file")
anonymous_struct_around :: proc(path: []^ast.Node) -> ^ast.Struct_Type {
	#reverse for node, i in path {
		#partial switch parent in node.derived {
		case ^ast.Ident, ^ast.Field, ^ast.Field_List:
			continue
		case ^ast.Struct_Type:
			if i > 0 {
				if declaration, is_value := path[i - 1].derived.(^ast.Value_Decl); is_value && !declaration.is_mutable {
					return nil
				}
			}
			return parent
		}
		break
	}
	return nil
}

@(private = "file")
can_be_identical :: proc(a, b: Shape) -> bool {
	if a.layout != b.layout || a.alignment != 0 && b.alignment != 0 && a.alignment != b.alignment {
		return false
	}
	for type, i in a.types {
		if type != "" && b.types[i] != "" && type != b.types[i] {
			return false
		}
	}
	return true
}

@(private = "file")
shape_of :: proc(search: ^usages.Search, session: ^sema.Session, file: ^syntax.File, structure: ^ast.Struct_Type) -> Shape {
	resolved: sema.Struct
	if type := sema.type_between(session, file, structure.pos.offset, structure.end.offset); type != nil && session == search.resolver {
		resolved, _ = type.variant.(sema.Struct)
	}
	shape := shape_of_fields(session, structure, resolved.fields, 0)
	if align := structure.align; align != nil {
		shape.alignment, _ = sema.value_between(session, file, align.pos.offset, align.end.offset).(i128)
	}
	return shape
}

@(private = "file")
shape_of_fields :: proc(session: ^sema.Session, structure: ^ast.Struct_Type, fields: []^sema.Symbol, depth: int) -> Shape {
	layout := strings.builder_make()
	types := make([dynamic]string)
	fmt.sbprint(&layout, structure.is_packed, structure.is_raw_union, structure.is_all_or_none)
	for field in structure.fields.list {
		tag, _, _ := strconv.unquote_string(field.tag.text)
		for name in field.names {
			ident := name.derived.(^ast.Ident) or_continue
			fmt.sbprintf(&layout, " %s %q %v %v", ident.name, tag, .Using in field.flags, .Subtype in field.flags)
			type := sema.type_of(session, fields[len(types)]) if len(types) < len(fields) else nil
			append(&types, signature_of(session, type, depth))
		}
	}
	return {layout = strings.to_string(layout), types = types[:]}
}

@(private = "file")
signature_of :: proc(session: ^sema.Session, type: ^sema.Type, depth: int) -> string {
	if type == nil || depth > MAX_TYPE_DEPTH {
		return ""
	}
	next := depth + 1
	#partial switch variant in type.variant {
	case sema.Basic:
		return fmt.aprint(variant.kind) if variant.kind != .Invalid else ""
	case sema.Named:
		if variant.origin == nil || len(variant.arguments) > 0 {
			return ""
		}
		if target, is_declared := sema.target_of(session, variant.origin); is_declared {
			return fmt.aprintf("%s.%s", os.dir(target.path), variant.origin.name)
		}
	case sema.Pointer:
		return around("^", signature_of(session, variant.element, next))
	case sema.Multi_Pointer:
		return around("[^]", signature_of(session, variant.element, next))
	case sema.Slice:
		return around("[]", signature_of(session, variant.element, next))
	case sema.Dynamic_Array:
		return around("[dynamic]", signature_of(session, variant.element, next))
	case sema.Array:
		if variant.generic_count == nil && variant.count > 0 {
			return around(fmt.aprintf("[%v %v]", variant.count, variant.is_simd), signature_of(session, variant.element, next))
		}
	case sema.Map:
		return around(around("map ", signature_of(session, variant.key, next)), signature_of(session, variant.value, next))
	case sema.Struct:
		if variant.node == nil || variant.node.align != nil {
			return ""
		}
		shape := shape_of_fields(session, variant.node, variant.fields, next)
		for field_type in shape.types {
			if field_type == "" {
				return ""
			}
		}
		return fmt.aprintf("struct{{%s %v}}", shape.layout, shape.types)
	}
	return ""
}

@(private = "file")
around :: proc(prefix, inner: string) -> string {
	if prefix == "" || inner == "" {
		return ""
	}
	return strings.concatenate({prefix, inner, ";"})
}
