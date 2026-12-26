package syntax

import "core:odin/ast"
import "core:strings"

@(private = "file", rodata)
FIXING_ATTRIBUTES := []string{
	"deferred_in",
	"deferred_in_by_ptr",
	"deferred_in_out",
	"deferred_in_out_by_ptr",
	"deferred_none",
	"deferred_out",
	"deferred_out_by_ptr",
	"export",
	"fini",
	"init",
	"instrumentation_enter",
	"instrumentation_exit",
	"link_name",
	"linkage",
	"test",
}

fixing_attribute :: proc(declaration: ^ast.Value_Decl) -> (name: string, ok: bool) {
	for attribute in declaration.attributes {
		for element in attribute.elems {
			key := element
			if pair, is_pair := element.derived.(^ast.Field_Value); is_pair {
				key = pair.field
			}
			ident := key.derived.(^ast.Ident) or_continue
			is_fixing := strings.has_prefix(ident.name, "objc_")
			for fixing in FIXING_ATTRIBUTES {
				is_fixing ||= ident.name == fixing
			}
			if is_fixing {
				return ident.name, true
			}
		}
	}
	return
}
