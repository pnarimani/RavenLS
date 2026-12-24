package sema

import "../syntax"
import "core:odin/ast"

Reading :: struct {
	c:          ^Program,
	in_program: ^Package_File,
	file:       ^syntax.File,
	start, end: int,
}

read_span :: proc(session: ^Session, file: ^syntax.File, start, end: int) -> (reading: Reading, ok: bool) {
	c := program_of(session)
	in_program := file_in_program(c, file)
	if in_program == nil || is_cancelled(c) {
		return
	}
	c.owner = in_program.package_
	visit := Visit{c = c, span = {start, end}, innermost = in_program.scope}
	visit_declarations(&visit, in_program, syntax.tree(file).decls[:])
	return {c, in_program, file, start, end}, !c.is_aborted
}

symbol_written :: proc(reading: Reading, node: ^ast.Node) -> ^Symbol {
	symbol := symbol_of_node(reading.c, reading.in_program, node)
	if symbol != nil {
		resolve_symbol(reading.c, symbol)
	}
	return symbol
}

walk_span :: proc(reading: Reading, visitor: ^ast.Visitor) {
	Walk :: struct {
		reading: Reading,
		outer:   ^ast.Visitor,
	}
	walk := Walk{reading, visitor}
	pruning := ast.Visitor {
		data = &walk,
		visit = proc(pruning: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			walk := (^Walk)(pruning.data)
			if node == nil {
				walk.outer->visit(nil)
				return nil
			}
			start, end := syntax.extent_of(node)
			if start > walk.reading.end || max(start, end) < walk.reading.start || walk.outer->visit(node) == nil {
				return nil
			}
			return pruning
		},
	}
	bodies := bodies_of(reading.in_program.package_)
	for declaration in syntax.tree(reading.file).decls {
		start, end := syntax.extent_of(declaration)
		if start > reading.end {
			return
		}
		if max(start, end) >= reading.start {
			syntax.walk_with_bodies(&pruning, reading.file, declaration, bodies)
		}
	}
}

enum_members_written :: proc(reading: Reading, node: ^ast.Enum_Type) -> []^Symbol {
	finding := reading.in_program.package_.memo[node]
	if finding == nil || finding.type == nil {
		return nil
	}
	enumeration := variant_of(finding.type, Enum)
	if enumeration == nil {
		return nil
	}
	for member in enumeration.values {
		resolve_symbol(reading.c, member)
	}
	return enumeration.values
}

import_declared :: proc(reading: Reading, node: ^ast.Import_Decl) -> ^Symbol {
	for declaration, i in reading.in_program.table.all {
		if declaration.node == &node.node {
			return symbol_of_declaration(reading.c, reading.in_program, i)
		}
	}
	return nil
}

call_written :: proc(reading: Reading, call: ^ast.Call_Expr) -> (parameters: []^Symbol, is_variadic, has_receiver: bool) {
	resolution := reading.in_program.package_.calls[call]
	if resolution == nil || len(resolution.candidates) == 0 || resolution.outcome != .Selected && len(resolution.candidates) > 1 {
		return
	}
	procedure := variant_of(resolution.candidates[0].type, Procedure)
	if procedure == nil {
		return
	}
	return procedure.parameters, procedure.is_variadic, passes_receiver(reading.in_program.package_, call)
}

values_written :: proc(reading: Reading, expression: ^ast.Expr) -> int {
	finding := reading.in_program.package_.memo[expression]
	if finding != nil && finding.type != nil && finding.mode != .Optional_Ok {
		if tuple, is_tuple := finding.type.variant.(Tuple); is_tuple {
			return len(tuple.types)
		}
	}
	return 1
}

is_type_written :: proc(reading: Reading, expression: ^ast.Expr) -> bool {
	written := unwrapped(expression)
	if written == nil {
		return false
	}
	#partial switch node in written.derived {
	case ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Map_Type, ^ast.Pointer_Type, ^ast.Multi_Pointer_Type, ^ast.Matrix_Type, ^ast.Bit_Set_Type, ^ast.Proc_Type, ^ast.Struct_Type, ^ast.Typeid_Type, ^ast.Distinct_Type:
		return true
	case ^ast.Selector_Expr:
		written = node.field
	}
	finding := reading.in_program.package_.memo[written]
	return finding != nil && finding.mode == .Type
}

is_list_written :: proc(reading: Reading, expression: ^ast.Expr) -> bool {
	finding := reading.in_program.package_.memo[unwrapped(expression)]
	if finding == nil {
		return false
	}
	type := base_type(dereferenced(finding.type))
	if type == nil {
		return false
	}
	#partial switch variant in type.variant {
	case Array, Slice, Dynamic_Array, Fixed_Dynamic_Array, Enumerated_Array, Soa, Enum:
		return true
	case Basic:
		return .String in variant.families
	}
	return false
}

type_name_written :: proc(reading: Reading, expression: ^ast.Expr) -> string {
	finding := reading.in_program.package_.memo[expression]
	if finding == nil || finding.type == nil {
		return ""
	}
	type := finding.type
	if pointer, is_pointer := type.variant.(Pointer); is_pointer && type.alias == nil {
		type = pointer.element
	}
	if type == nil {
		return ""
	}
	if type.alias != nil {
		return type.alias.name
	}
	named, is_named := type.variant.(Named)
	return named.symbol.name if is_named && named.symbol != nil else ""
}

is_runtime :: proc(reading: Reading, package_: ^Package) -> bool {
	return package_ == runtime_package(reading.c)
}
