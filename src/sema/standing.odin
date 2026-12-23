package sema

import "../syntax"
import "core:odin/ast"
import "core:slice"
import "core:strings"

Relation :: enum u8 {
	Local,
	Itself,
	Member,
	Parameter,
}

Standing :: struct {
	directory:   string,
	path:        string,
	declaration: string,
	member:      string,
	relation:    Relation,
	visibility:  Visibility,
}

standing_of :: proc(session: ^Session, symbol: ^Symbol) -> (standing: Standing) {
	if symbol == nil || symbol.package_ == nil || symbol.ident == nil {
		return
	}
	standing.directory = symbol.package_.directory
	for &file in symbol.package_.files {
		if file.file != symbol.file {
			continue
		}
		index := enclosing_declaration(&file, symbol.ident.pos.offset)
		if index == NO_DECLARATION {
			return
		}
		declaration := &file.table.all[index]
		standing.relation, standing.member = relation_to(declaration, symbol.ident)
		standing.declaration = declaration.name
		standing.visibility = declaration.visibility
		standing.path = file.file.path if declaration.visibility == .File || symbol.kind == .Library else ""
	}
	return
}

@(private = "file")
enclosing_declaration :: proc(file: ^Package_File, offset: int) -> int {
	low, high := 0, len(file.table.all)
	for low < high {
		middle := (low + high) / 2
		if file.table.all[middle].offset <= offset {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return low - 1
}

@(private = "file")
relation_to :: proc(declaration: ^Declaration, ident: ^ast.Node) -> (relation: Relation, member: string) {
	if declaration.ident == ident {
		return .Itself, ""
	}
	node, is_value := declaration.node.derived.(^ast.Value_Decl)
	if !is_value || declaration.index >= len(node.values) || node.values[declaration.index] == nil {
		return
	}
	#partial switch value in unwrapped(node.values[declaration.index]).derived {
	case ^ast.Struct_Type:
		if name := name_in_fields(value.fields, ident); name != "" {
			return .Member, name
		}
		if name := name_in_fields(value.poly_params, ident); name != "" {
			return .Parameter, name
		}
	case ^ast.Union_Type:
		if name := name_in_fields(value.poly_params, ident); name != "" {
			return .Parameter, name
		}
	case ^ast.Enum_Type:
		for field in value.fields {
			pair, is_pair := field.derived.(^ast.Field_Value)
			if found, is_ident := ident_of(pair.field if is_pair else field); is_ident && found == ident {
				return .Member, found.name
			}
		}
	case ^ast.Bit_Field_Type:
		for field in value.fields {
			if found, is_ident := ident_of(field.name); is_ident && found == ident {
				return .Member, found.name
			}
		}
	case ^ast.Proc_Lit:
		if name := name_in_fields(value.type.params, ident); name != "" {
			return .Parameter, name
		}
	case ^ast.Proc_Type:
		if name := name_in_fields(value.params, ident); name != "" {
			return .Parameter, name
		}
	}
	return
}

@(private = "file")
name_in_fields :: proc(list: ^ast.Field_List, ident: ^ast.Node) -> string {
	if list == nil {
		return ""
	}
	for field in list.list {
		for name in field.names {
			if found, is_ident := ident_of(name); is_ident && found == ident {
				return found.name
			}
		}
	}
	return ""
}

type_of_expression :: proc(session: ^Session, file: ^syntax.File, expression: ^ast.Node) -> ^Type {
	in_program := file_in_program(program_of(session), file)
	if in_program == nil {
		return nil
	}
	finding := in_program.package_.memo[expression]
	return single_value(session.program, operand_of_finding(finding)).type if finding != nil else nil
}

holds_its_parts :: proc(type: ^Type) -> bool {
	base := base_type(type)
	if base == nil {
		return false
	}
	#partial switch variant in base.variant {
	case Struct, Array, Enumerated_Array, Matrix, Bit_Field, Map, Fixed_Dynamic_Array:
		return true
	case Soa:
		return variant.kind == .Fixed || variant.kind == .Fixed_Dynamic
	}
	return false
}

method_name_of :: proc(symbol: ^Symbol) -> string {
	if symbol == nil || symbol.node == nil {
		return ""
	}
	declaration, is_value := symbol.node.derived.(^ast.Value_Decl)
	if !is_value {
		return ""
	}
	value, _ := attribute_value(declaration.attributes[:], "objc_name")
	literal, is_literal := node_as(value, ^ast.Basic_Lit)
	return strings.trim(literal.tok.text, "\"`") if is_literal else ""
}

groups_with :: proc(session: ^Session, symbol: ^Symbol, allocator := context.allocator) -> []string {
	c := program_of(session)
	groups := make([dynamic]string, allocator)
	if symbol == nil || symbol.package_ == nil {
		return nil
	}
	for candidate in names_in_package(session, symbol.package_, context.temp_allocator) {
		resolve_symbol(c, candidate)
		if candidate.kind == .Group && slice.contains(members_of_group(c, candidate), symbol) {
			append(&groups, clone_string(candidate.name, allocator))
		}
	}
	return groups[:]
}

imported_directory :: proc(symbol: ^Symbol) -> string {
	return symbol.imported.directory if symbol.kind == .Import && symbol.imported != nil else ""
}
