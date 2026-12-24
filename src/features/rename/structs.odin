package rename

import "../../sema"
import "../../refactor"
import "../../usages"
import "base:runtime"
import "core:fmt"
import "core:odin/ast"

@(private)
check_identical_structs :: proc(plan: ^Plan) {
	search, subject := plan.search, plan.subject
	declared := subject.declarations[0]
	file := usages.file_at(search, declared.path)
	own, _ := sema.occurrence_at(usages.session_for(search, file), file, declared.offset)
	structure := anonymous_struct_around(own.path)
	if structure == nil {
		return
	}
	names := names_of_fields(structure)
	for path in usages.candidates(search, subject, subject.name) {
		if refactor.is_cancelled(plan) {
			return
		}
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		other := usages.file_at(search, path)
		if other == nil {
			continue
		}
		for found in sema.occurrences_of(usages.session_for(search, other), other, subject.name, context.temp_allocator) {
			if refactor.is_planned(plan, path, found.start) {
				continue
			}
			if identical := anonymous_struct_around(found.path); identical != nil && names_of_fields(identical, context.temp_allocator) == names {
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
names_of_fields :: proc(structure: ^ast.Struct_Type, allocator := context.allocator) -> string {
	names := make([dynamic]byte, allocator)
	for field in structure.fields.list {
		for name in field.names {
			if ident, is_ident := name.derived.(^ast.Ident); is_ident {
				append(&names, ident.name)
				append(&names, ' ')
			}
		}
	}
	return string(names[:])
}
