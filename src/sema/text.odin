package sema

import "core:fmt"
import "core:odin/ast"
import "core:strings"

@(private)
MAX_TEXT_DEPTH :: 12

text_of_type :: proc(session: ^Session, type: ^Type, allocator := context.allocator) -> string {
	builder := strings.builder_make(allocator)
	write_type(program_of(session), &builder, type)
	return strings.to_string(builder)
}

shown_text_of_type :: proc(session: ^Session, type: ^Type, allocator := context.allocator) -> string {
	c := program_of(session)
	outer := c.shows_aliases
	c.shows_aliases = true
	defer c.shows_aliases = outer
	return text_of_type(session, type, allocator)
}

text_of_definition :: proc(session: ^Session, type: ^Type, allocator := context.allocator) -> string {
	defined := type
	for _ in 0 ..< MAX_DEPTH {
		named := exact_variant(defined, Named) or_break
		defined = named.base
	}
	return text_of_type(session, defined, allocator)
}

text_of_value :: proc(value: Value, allocator := context.allocator) -> string {
	builder := strings.builder_make(allocator)
	write_value(nil, &builder, value)
	return strings.to_string(builder)
}

@(private = "file")
write_value :: proc(c: ^Program, builder: ^strings.Builder, value: Value) {
	switch known in value {
	case bool:
		fmt.sbprint(builder, known)
	case i128:
		fmt.sbprint(builder, known)
	case f64:
		fmt.sbprint(builder, known)
	case string:
		fmt.sbprintf(builder, "%q", known)
	case ^Type:
		if c != nil {
			write_type(c, builder, known)
		}
	case ^Compound:
		if known != nil {
			strings.write_string(builder, text_of_node(known))
		}
	}
}

@(private = "file")
text_of_node :: proc(compound: ^Compound) -> string {
	node := compound.node
	if node == nil {
		return "{}"
	}
	if compound.scope == nil {
		return ""
	}
	return file_of(compound.scope).text[node.pos.offset:node.end.offset]
}

@(private = "file")
hides_builtin :: proc(c: ^Program, alias: ^Symbol) -> bool {
	builtin, is_known := c.universe[alias.name]
	return is_known && builtin != alias
}

@(private)
write_type :: proc(c: ^Program, b: ^strings.Builder, type: ^Type, depth := 0) {
	if type == nil {
		strings.write_string(b, "unknown")
		return
	}
	if depth > MAX_TEXT_DEPTH {
		strings.write_string(b, "...")
		return
	}
	next := depth + 1
	if type.alias != nil && c.spelling != nil {
		spell_alias(c, b, type.alias)
		return
	}
	if type.alias != nil && c.shows_aliases && !hides_builtin(c, type.alias) {
		strings.write_string(b, type.alias.name)
		return
	}
	if c.spelling != nil && is_cut_or_unwritable(c, b, type) {
		return
	}
	switch variant in type.variant {
	case Basic:
		if c.spelling != nil {
			spell_builtin(c, variant.name)
		}
		strings.write_string(b, variant.name)
	case Named:
		write_named(c, type, b, variant, next)
	case Pointer:
		write_wrapped(c, b, "^", variant.element, next)
	case Multi_Pointer:
		write_wrapped(c, b, "[^]", variant.element, next)
	case Soa_Pointer:
		write_wrapped(c, b, "#soa ^", variant.element, next)
	case Slice:
		write_wrapped(c, b, "[]", variant.element, next)
	case Dynamic_Array:
		write_wrapped(c, b, "[dynamic]", variant.element, next)
	case Array:
		strings.write_string(b, "#simd[" if variant.is_simd else "[")
		write_count(c, b, variant.count, variant.generic_count)
		write_wrapped(c, b, "]", variant.element, next)
	case Fixed_Dynamic_Array:
		strings.write_string(b, "[dynamic; ")
		write_count(c, b, variant.capacity, variant.generic_capacity)
		write_wrapped(c, b, "]", variant.element, next)
	case Enumerated_Array:
		strings.write_string(b, "#sparse[" if variant.is_sparse else "[")
		write_type(c, b, variant.index, next)
		write_wrapped(c, b, "]", variant.element, next)
	case Soa:
		write_soa(c, b, variant, next)
	case Map:
		write_wrapped(c, b, "map[", variant.key, next)
		write_wrapped(c, b, "]", variant.value, next)
	case Struct:
		write_struct(c, b, &type.variant.(Struct), next)
	case Union:
		write_union(c, b, &type.variant.(Union), next)
	case Enum:
		write_wrapped(c, b, "enum ", variant.base, next)
		strings.write_string(b, " {")
		for value, i in variant.values {
			write_separator(b, i)
			strings.write_string(b, value.name)
		}
		strings.write_string(b, "}")
	case Bit_Set:
		strings.write_string(b, "bit_set[")
		if variant.is_range && (c.spelling != nil || c.shows_aliases) && is_basic(variant.element, .Rune) {
			fmt.sbprintf(b, "%q..=%q", rune(variant.lower), rune(variant.upper))
		} else if variant.is_range {
			fmt.sbprintf(b, "%d..=%d", variant.lower, variant.upper)
		} else {
			write_type(c, b, variant.element, next)
		}
		if variant.underlying != nil {
			write_wrapped(c, b, "; ", variant.underlying, next)
		}
		strings.write_string(b, "]")
	case Bit_Field:
		write_bit_field(c, b, variant, next)
	case Matrix:
		strings.write_string(b, "#row_major matrix[" if variant.is_row_major else "matrix[")
		write_count(c, b, variant.rows, variant.generic_rows)
		strings.write_string(b, ", ")
		write_count(c, b, variant.columns, variant.generic_columns)
		write_wrapped(c, b, "]", variant.element, next)
	case Procedure:
		write_procedure(c, b, &type.variant.(Procedure), next)
	case Tuple:
		for element, i in variant.types {
			write_separator(b, i)
			write_type(c, b, element, next)
		}
	case Generic:
		if c.spelling != nil {
			spell_generic(c, b, variant.name)
			return
		}
		strings.write_string(b, "$")
		strings.write_string(b, variant.name)
		if variant.specialization != nil {
			write_wrapped(c, b, "/", variant.specialization, next)
		}
	case:
		strings.write_string(b, "unknown")
	}
}

@(private)
write_separator :: proc(b: ^strings.Builder, index: int) {
	if index > 0 {
		strings.write_string(b, ", ")
	}
}

@(private = "file")
is_cut_or_unwritable :: proc(c: ^Program, b: ^strings.Builder, type: ^Type) -> bool {
	spelling := c.spelling
	short: string
	#partial switch variant in type.variant {
	case Struct:
		short = "struct {…}"
	case Union:
		short = "union {…}"
	case Enum:
		short = "enum {…}"
	case Bit_Field:
		short = "bit_field {…}"
	case Procedure:
		short = "proc(…) -> …" if len(variant.results) > 0 else "proc(…)"
	case Soa, Soa_Pointer, Tuple:
		spelling.is_writable = false
		return false
	case Bit_Set:
		spelling.is_writable &&= !variant.is_range || is_basic(variant.element, .Rune)
		return false
	case:
		return false
	}
	spelling.is_writable = false
	if spelling.is_short {
		strings.write_string(b, short)
	}
	return spelling.is_short
}

@(private = "file")
write_wrapped :: proc(c: ^Program, b: ^strings.Builder, prefix: string, element: ^Type, depth: int) {
	strings.write_string(b, prefix)
	write_type(c, b, element, depth)
}

@(private = "file")
write_count :: proc(c: ^Program, b: ^strings.Builder, count: i64, generic: ^Type) {
	if unbound, is_generic_count := exact_variant(generic, Generic); is_generic_count {
		if c.spelling != nil {
			spell_generic(c, b, unbound.name)
			return
		}
		strings.write_string(b, "$")
		strings.write_string(b, unbound.name)
		return
	}
	strings.write_i64(b, count)
}

@(private = "file")
write_named :: proc(c: ^Program, type: ^Type, b: ^strings.Builder, named: Named, depth: int) {
	if named.symbol == nil {
		strings.write_string(b, "unknown")
	} else if c.spelling != nil {
		spell_name(c, b, named.symbol, type if len(named.arguments) == 0 else nil)
	} else {
		strings.write_string(b, named.symbol.name)
	}
	if len(named.arguments) == 0 {
		return
	}
	strings.write_string(b, "(")
	if c.spelling != nil && c.spelling.is_short {
		strings.write_string(b, "…)")
		return
	}
	for argument, i in named.arguments {
		write_separator(b, i)
		if argument.value == nil && argument.type != nil {
			if unbound, is_unbound := argument.type.variant.(Generic); is_unbound && c.spelling == nil {
				strings.write_string(b, "$")
				strings.write_string(b, unbound.name)
				continue
			}
		}
		if c.spelling == nil {
			strings.write_string(b, "$")
			strings.write_string(b, argument.name)
			strings.write_string(b, "=")
		}
		if argument.value != nil {
			if c.spelling != nil {
				#partial switch _ in argument.value {
				case bool, i128:
				case:
					c.spelling.is_writable = false
				}
			}
			write_value(c, b, argument.value)
		} else {
			write_type(c, b, argument.type, depth)
		}
	}
	strings.write_string(b, ")")
}

@(private = "file")
write_soa :: proc(c: ^Program, b: ^strings.Builder, soa: Soa, depth: int) {
	strings.write_string(b, "#soa[")
	switch soa.kind {
	case .Fixed:
		write_count(c, b, soa.count, soa.generic_count)
	case .Slice:
	case .Dynamic:
		strings.write_string(b, "dynamic")
	case .Fixed_Dynamic:
		strings.write_string(b, "dynamic; ")
		write_count(c, b, soa.count, soa.generic_count)
	}
	write_wrapped(c, b, "]", soa.element, depth)
}

@(private = "file")
write_struct :: proc(c: ^Program, b: ^strings.Builder, record: ^Struct, depth: int) {
	strings.write_string(b, "struct ")
	if record.is_packed {
		strings.write_string(b, "#packed ")
	}
	if record.is_raw_union {
		strings.write_string(b, "#raw_union ")
	}
	if alignment := explicit_alignment(c, record); alignment > 0 {
		fmt.sbprintf(b, "#align %d ", alignment)
	}
	strings.write_string(b, "{")
	if !record.is_generic {
		for field, i in record.fields {
			write_separator(b, i)
			if .Using in field.flags {
				strings.write_string(b, "using ")
			}
			strings.write_string(b, field.name)
			write_wrapped(c, b, ": ", type_of_symbol(c, field), depth)
		}
	}
	strings.write_string(b, "}")
}

@(private = "file")
write_union :: proc(c: ^Program, b: ^strings.Builder, found: ^Union, depth: int) {
	strings.write_string(b, "union ")
	#partial switch found.kind {
	case .no_nil:
		strings.write_string(b, "#no_nil ")
	case .shared_nil:
		strings.write_string(b, "#shared_nil ")
	}
	strings.write_string(b, "{")
	if !found.is_generic {
		for variant, i in variants_of(c, found) {
			write_separator(b, i)
			write_type(c, b, variant, depth)
		}
	}
	strings.write_string(b, "}")
}

@(private = "file")
write_bit_field :: proc(c: ^Program, b: ^strings.Builder, record: Bit_Field, depth: int) {
	write_wrapped(c, b, "bit_field ", record.backing, depth)
	strings.write_string(b, " {")
	for field, i in record.fields {
		write_separator(b, i)
		strings.write_string(b, field.name)
		write_wrapped(c, b, ": ", type_of_symbol(c, field), depth)
		if size := size_of_bit_field(c, field); size > 0 {
			fmt.sbprintf(b, " | %d", size)
		}
	}
	strings.write_string(b, " }")
}

@(private)
size_of_bit_field :: proc(c: ^Program, field: ^Symbol) -> i64 {
	source, is_field := field.node.derived.(^ast.Bit_Field_Field)
	return constant_integer(check_value(c, field.scope, source.bit_size)) if is_field else 0
}

@(private = "file")
write_procedure :: proc(c: ^Program, b: ^strings.Builder, procedure: ^Procedure, depth: int) {
	write_convention(b, procedure)
	strings.write_string(b, "(")
	for parameter, i in procedure.parameters {
		write_separator(b, i)
		if .C_Variadic in parameter.flags {
			strings.write_string(b, "#c_vararg ")
		}
		write_parameter(c, b, parameter, depth)
	}
	strings.write_string(b, ")")
	if procedure.is_diverging {
		strings.write_string(b, " -> !")
		return
	}
	if len(procedure.results) == 0 {
		return
	}
	strings.write_string(b, " -> ")
	if len(procedure.results) > 1 {
		strings.write_string(b, "(")
	}
	for result, i in procedure.results {
		write_separator(b, i)
		write_type(c, b, type_of_symbol(c, result), depth)
	}
	if len(procedure.results) > 1 {
		strings.write_string(b, ")")
	}
}

@(private)
write_convention :: proc(b: ^strings.Builder, procedure: ^Procedure) {
	strings.write_string(b, "proc")
	if procedure.convention != "odin" && procedure.convention != "" {
		fmt.sbprintf(b, " %q ", procedure.convention)
	}
}

@(private)
write_parameter :: proc(c: ^Program, b: ^strings.Builder, parameter: ^Symbol, depth: int) {
	type := type_of_symbol(c, parameter)
	if .Polymorphic in parameter.flags {
		strings.write_string(b, "$")
		strings.write_string(b, parameter.name)
		strings.write_string(b, ": ")
		if parameter.kind == .Type {
			strings.write_string(b, "typeid")
			if unbound, is_unbound := exact_variant(type, Generic); is_unbound && unbound.specialization != nil {
				write_wrapped(c, b, "/", unbound.specialization, depth)
			}
			return
		}
	}
	if .Variadic in parameter.flags {
		write_wrapped(c, b, "..", element_of(type), depth)
		return
	}
	write_type(c, b, type, depth)
}
