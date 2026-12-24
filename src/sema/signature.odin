package sema

import "core:odin/ast"
import "core:strings"

Signature :: struct {
	text:       string,
	parameters: []Signature_Parameter,
}

Signature_Parameter :: struct {
	symbol:        ^Symbol,
	start, end:    int,
	default_value: string,
}

signature_of :: proc(session: ^Session, type: ^Type, allocator := context.allocator) -> (signature: Signature, ok: bool) {
	c := program_of(session)
	procedure := variant_of(dereferenced(type), Procedure)
	if procedure == nil {
		return
	}
	outer := c.shows_aliases
	c.shows_aliases = true
	defer c.shows_aliases = outer
	b := strings.builder_make(allocator)
	parameters := make([]Signature_Parameter, len(procedure.parameters), allocator)
	write_convention(&b, procedure)
	strings.write_string(&b, "(")
	for parameter, i in procedure.parameters {
		write_separator(&b, i)
		parameters[i].symbol = parameter
		parameters[i].start = strings.builder_len(b)
		parameters[i].default_value = write_named_parameter(c, &b, parameter)
		parameters[i].end = strings.builder_len(b)
	}
	strings.write_string(&b, ")")
	write_named_results(c, &b, procedure)
	return {strings.to_string(b), parameters}, true
}

@(private = "file")
write_named_results :: proc(c: ^Program, b: ^strings.Builder, procedure: ^Procedure) {
	if procedure.is_diverging {
		strings.write_string(b, " -> !")
		return
	}
	if len(procedure.results) == 0 {
		return
	}
	is_grouped := len(procedure.results) > 1 || is_named(procedure.results[0])
	strings.write_string(b, " -> (" if is_grouped else " -> ")
	for result, i in procedure.results {
		write_separator(b, i)
		write_named_parameter(c, b, result)
	}
	if is_grouped {
		strings.write_string(b, ")")
	}
}

@(private = "file")
is_named :: proc(parameter: ^Symbol) -> bool {
	return parameter.name != "" && parameter.name != "_"
}

@(private = "file")
write_named_parameter :: proc(c: ^Program, b: ^strings.Builder, parameter: ^Symbol) -> (default_value: string) {
	field, is_field := parameter.node.derived.(^ast.Field)
	has_default := is_field && field.default_value != nil
	is_inferred := has_default && field.type == nil
	if .C_Variadic in parameter.flags {
		strings.write_string(b, "#c_vararg ")
	}
	if is_named(parameter) && .Polymorphic not_in parameter.flags {
		strings.write_string(b, parameter.name)
		strings.write_string(b, " :" if is_inferred else ": ")
	}
	if !is_inferred {
		write_parameter(c, b, parameter, 0)
	}
	if has_default {
		default_value = parameter.file.text[field.default_value.pos.offset:field.default_value.end.offset]
		strings.write_string(b, "= " if is_inferred else " = ")
		strings.write_string(b, default_value)
	}
	return
}
