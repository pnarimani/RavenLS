package refactor

import "../sema"
import "../syntax"
import "core:fmt"
import "core:odin/ast"
import "core:os"
import "core:strings"

@(private = "file")
MAX_DEPTH :: 12

@(private = "file")
Selector :: ast.Selector_Expr

@(private = "file")
Writer :: struct {
	text:    ^Text,
	session: ^sema.Session,
	file:    ^syntax.File,
	at:      int,
	depth:   int,
}

write_type :: proc(text: ^Text, session: ^sema.Session, file: ^syntax.File, type: ^sema.Type, at: int) -> (reason: Reason) {
	writer := Writer{text, session, file, at, 0}
	return write_part(&writer, type)
}

@(private)
write_name :: proc(text: ^Text, session: ^sema.Session, file: ^syntax.File, symbol: ^sema.Symbol, at: int) -> (reason: Reason) {
	writer := Writer{text, session, file, at, 0}
	return write_reference(&writer, symbol)
}

@(private = "file")
write_part :: proc(w: ^Writer, type: ^sema.Type) -> (reason: Reason) {
	if type == nil {
		return "the type is unknown"
	}
	if w.depth > MAX_DEPTH {
		return "the type is too long to write"
	}
	w.depth += 1
	defer w.depth -= 1
	switch variant in type.variant {
	case sema.Basic:
		return write_basic(w, variant)
	case sema.Named:
		return write_named(w, variant)
	case sema.Pointer:
		return write_wrapped(w, "^", variant.element)
	case sema.Multi_Pointer:
		return write_wrapped(w, "[^]", variant.element)
	case sema.Soa_Pointer:
		return write_wrapped(w, "#soa ^", variant.element)
	case sema.Slice:
		return write_wrapped(w, "[]", variant.element)
	case sema.Dynamic_Array:
		return write_wrapped(w, "[dynamic]", variant.element)
	case sema.Array:
		write(w.text, "#simd[" if variant.is_simd else "[")
		write_count(w, variant.count, variant.generic_count) or_return
		return write_wrapped(w, "]", variant.element)
	case sema.Fixed_Dynamic_Array:
		write(w.text, "[dynamic; ")
		write_count(w, variant.capacity, variant.generic_capacity) or_return
		return write_wrapped(w, "]", variant.element)
	case sema.Enumerated_Array:
		write(w.text, "#sparse[" if variant.is_sparse else "[")
		write_part(w, variant.index) or_return
		return write_wrapped(w, "]", variant.element)
	case sema.Soa:
		write(w.text, "#soa[")
		switch variant.kind {
		case .Fixed:
			write_count(w, variant.count, variant.generic_count) or_return
		case .Slice:
		case .Dynamic:
			write(w.text, "dynamic")
		case .Fixed_Dynamic:
			write(w.text, "dynamic; ")
			write_count(w, variant.count, variant.generic_count) or_return
		}
		return write_wrapped(w, "]", variant.element)
	case sema.Map:
		write_wrapped(w, "map[", variant.key) or_return
		return write_wrapped(w, "]", variant.value)
	case sema.Bit_Set:
		write(w.text, "bit_set[")
		if variant.is_range {
			write(w.text, fmt.aprintf("%d..=%d", variant.lower, variant.upper))
		} else {
			write_part(w, variant.element) or_return
		}
		if variant.underlying != nil {
			write_wrapped(w, "; ", variant.underlying) or_return
		}
		write(w.text, "]")
	case sema.Matrix:
		write(w.text, "#row_major matrix[" if variant.is_row_major else "matrix[")
		write_count(w, variant.rows, variant.generic_rows) or_return
		write(w.text, ", ")
		write_count(w, variant.columns, variant.generic_columns) or_return
		return write_wrapped(w, "]", variant.element)
	case sema.Procedure:
		procedure := variant
		return write_procedure(w, &procedure)
	case sema.Generic:
		if sema.name_in_the_way(w.session, w.file, w.at, variant.name) == nil {
			return fmt.aprintf("the type '$%s' has no name here", variant.name)
		}
		write(w.text, variant.name)
	case sema.Tuple:
		return "there are several values"
	case sema.Struct, sema.Union, sema.Enum, sema.Bit_Field:
		return "the type has no name"
	case:
		return "the type is unknown"
	}
	return nil
}

@(private = "file")
write_wrapped :: proc(w: ^Writer, prefix: string, element: ^sema.Type) -> (reason: Reason) {
	write(w.text, prefix)
	return write_part(w, element)
}

@(private = "file")
write_basic :: proc(w: ^Writer, basic: sema.Basic) -> (reason: Reason) {
	if .Untyped in basic.families || basic.kind == .Invalid {
		return "the type is unknown"
	}
	if found := sema.name_in_the_way(w.session, w.file, w.at, basic.name); found != nil && found.file != nil {
		if site, is_declared := sema.declaration_of(w.session, found); is_declared && os.base(os.dir(site.file.path)) != "builtin" {
			return fmt.aprintf("'%s' means something else here", basic.name)
		}
	}
	write(w.text, basic.name)
	return nil
}

@(private = "file")
write_named :: proc(w: ^Writer, named: sema.Named) -> (reason: Reason) {
	symbol := named.origin if len(named.arguments) > 0 && named.origin != nil else named.symbol
	if symbol == nil {
		return "the type has no name"
	}
	write_reference(w, symbol) or_return
	if len(named.arguments) == 0 {
		return nil
	}
	write(w.text, "(")
	for argument, i in named.arguments {
		if i > 0 {
			write(w.text, ", ")
		}
		if argument.value != nil {
			if _, is_type := argument.value.(^sema.Type); !is_type {
				written := sema.text_of_value(argument.value)
				if written == "" {
					return "an argument of the type cannot be written"
				}
				write(w.text, written)
				continue
			}
		}
		write_part(w, argument.type) or_return
	}
	write(w.text, ")")
	return nil
}

@(private = "file")
write_built_in :: proc(w: ^Writer, name: string) -> (reason: Reason) {
	switch name {
	case "Odin_OS_Type":
		write(w.text, "type_of(ODIN_OS)")
	case "Odin_Arch_Type":
		write(w.text, "type_of(ODIN_ARCH)")
	case "Odin_Endian_Type":
		write(w.text, "type_of(ODIN_ENDIAN)")
	case "Odin_Build_Mode_Type":
		write(w.text, "type_of(ODIN_BUILD_MODE)")
	case:
		if strings.has_prefix(name, "Odin_") {
			return fmt.aprintf("'%s' cannot be named here", name)
		}
		write(w.text, name)
	}
	return nil
}

@(private = "file")
write_reference :: proc(w: ^Writer, symbol: ^sema.Symbol) -> (reason: Reason) {
	found := sema.name_in_the_way(w.session, w.file, w.at, symbol.name)
	site, is_declared := sema.declaration_of(w.session, symbol)
	if !is_declared {
		return write_built_in(w, symbol.name)
	}
	target := sema.Target{site.file.path, site.start}
	if found != nil && sema.is_target(w.session, found, target) {
		refer(w.text, symbol.name, {fmt.aprint(target.path), target.offset})
		return nil
	}
	directory := os.dir(site.file.path)
	if directory == os.dir(w.file.path) || os.base(directory) == "builtin" {
		return fmt.aprintf("'%s' cannot be named here", symbol.name)
	}
	if symbol.visibility != .Public || symbol.scope == nil || symbol.scope.kind != .File {
		return fmt.aprintf("'%s' is private to its package", symbol.name)
	}
	alias := package_alias(w.text.plan, w.file, directory) or_return
	write(w.text, alias, ".")
	refer(w.text, symbol.name, {fmt.aprint(target.path), target.offset})
	return nil
}

@(private = "file")
write_count :: proc(w: ^Writer, count: i64, generic: ^sema.Type) -> (reason: Reason) {
	if generic != nil {
		if unbound, is_generic := generic.variant.(sema.Generic); is_generic {
			if unbound.name == "" {
				return "the length is unknown"
			}
			return write_part(w, generic)
		}
	}
	write(w.text, fmt.aprint(count))
	return nil
}

@(private = "file")
write_procedure :: proc(w: ^Writer, procedure: ^sema.Procedure) -> (reason: Reason) {
	if procedure.is_generic || procedure.is_c_variadic {
		return "the type of the procedure cannot be written"
	}
	write(w.text, "proc")
	if procedure.convention != "" && procedure.convention != "odin" {
		write(w.text, " \"", procedure.convention, "\" ")
	}
	write(w.text, "(")
	for parameter, i in procedure.parameters {
		if i > 0 {
			write(w.text, ", ")
		}
		type := sema.type_of(w.session, parameter)
		if .Variadic in parameter.flags {
			element: ^sema.Type
			if type != nil {
				if slice, is_slice := type.variant.(sema.Slice); is_slice {
					element = slice.element
				}
			}
			write(w.text, "..")
			write_part(w, element) or_return
			continue
		}
		write_part(w, type) or_return
	}
	write(w.text, ")")
	if procedure.is_diverging {
		write(w.text, " -> !")
		return nil
	}
	if len(procedure.results) == 0 {
		return nil
	}
	write(w.text, " -> (" if len(procedure.results) > 1 else " -> ")
	for result, i in procedure.results {
		if i > 0 {
			write(w.text, ", ")
		}
		write_part(w, sema.type_of(w.session, result)) or_return
	}
	if len(procedure.results) > 1 {
		write(w.text, ")")
	}
	return nil
}

copy_qualified :: proc(text: ^Text, session: ^sema.Session, source: ^syntax.File, start, end: int, destination: ^syntax.File, at: int) -> (reason: Reason) {
	found := sema.occurrences_at(session, source, identifiers_in(source.text, start, end), context.temp_allocator)
	written := start
	for occurrence in found {
		symbol := occurrence.written
		if symbol == nil || occurrence.start < written {
			continue
		}
		qualified, is_member := qualifier_at(occurrence)
		if symbol.kind == .Import && qualified != nil {
			site, is_known := sema.package_site(session, symbol.imported)
			if !is_known {
				continue
			}
			directory := os.dir(site.file.path)
			copy_code(text, source, written, occurrence.start)
			if directory == os.dir(destination.path) {
				written = qualified.field.pos.offset
				continue
			}
			alias := package_alias(text.plan, destination, directory) or_return
			write(text, alias)
			written = occurrence.end
			continue
		}
		if is_member || symbol.scope == nil || symbol.scope.kind != .File || symbol.kind == .Import {
			continue
		}
		site := sema.declaration_of(session, symbol) or_continue
		directory := os.dir(site.file.path)
		if directory != os.dir(source.path) {
			continue
		}
		if symbol.visibility == .File && destination.path != site.file.path {
			return fmt.aprintf("'%s' is private to its file", symbol.name)
		}
		if directory == os.dir(destination.path) {
			continue
		}
		if symbol.visibility != .Public {
			return fmt.aprintf("'%s' is private to its package", symbol.name)
		}
		copy_code(text, source, written, occurrence.start)
		alias := package_alias(text.plan, destination, directory) or_return
		write(text, alias, ".")
		written = occurrence.start
	}
	copy_code(text, source, written, end)
	return nil
}

@(private = "file")
qualifier_at :: proc(occurrence: sema.Occurrence) -> (qualified: ^Selector, is_member: bool) {
	if len(occurrence.path) < 2 {
		return
	}
	node := occurrence.path[len(occurrence.path) - 1]
	#partial switch parent in occurrence.path[len(occurrence.path) - 2].derived {
	case ^Selector:
		if parent.expr == node {
			return parent, false
		}
		return nil, parent.field == node
	}
	return
}
