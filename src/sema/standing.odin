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

is_same_declaration :: proc(a, b: Standing) -> bool {
	ignoring_visibility := b
	ignoring_visibility.visibility = a.visibility
	return a == ignoring_visibility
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
	if !is_value {
		return
	}
	value := node.values[declaration.index] if declaration.index < len(node.values) else node.type
	if value == nil {
		return
	}
	#partial switch holder in unwrapped(value).derived {
	case ^ast.Struct_Type:
		if name := name_in_fields(holder.poly_params, ident); name != "" {
			return .Parameter, name
		}
	case ^ast.Union_Type:
		if name := name_in_fields(holder.poly_params, ident); name != "" {
			return .Parameter, name
		}
	case ^ast.Proc_Lit:
		if name := name_in_fields(holder.type.params, ident); name != "" {
			return .Parameter, name
		}
		return
	case ^ast.Proc_Type:
		if name := name_in_fields(holder.params, ident); name != "" {
			return .Parameter, name
		}
		return
	}
	if name := path_of_member(value, ident); name != "" {
		return .Member, name
	}
	return
}

@(private = "file")
path_of_member :: proc(type: ^ast.Expr, ident: ^ast.Node) -> string {
	if type == nil || ident.pos.offset < type.pos.offset || type.end.offset < ident.pos.offset {
		return ""
	}
	#partial switch node in unwrapped(type).derived {
	case ^ast.Struct_Type:
		if name := name_in_fields(node.fields, ident); name != "" {
			return name
		}
		if node.fields == nil {
			return ""
		}
		for field in node.fields.list {
			inner := path_of_member(field.type, ident)
			if inner == "" || len(field.names) == 0 {
				continue
			}
			holder := ident_of(field.names[0]) or_break
			return inner if holder.name == "_" else strings.concatenate({holder.name, ".", inner}, context.temp_allocator)
		}
	case ^ast.Enum_Type:
		for field in node.fields {
			pair, is_pair := field.derived.(^ast.Field_Value)
			if found, is_ident := ident_of(pair.field if is_pair else field); is_ident && found == ident {
				return found.name
			}
		}
	case ^ast.Bit_Field_Type:
		for field in node.fields {
			if found, is_ident := ident_of(field.name); is_ident && found == ident {
				return found.name
			}
		}
	case ^ast.Array_Type:
		return path_of_member(node.elem, ident)
	case ^ast.Dynamic_Array_Type:
		return path_of_member(node.elem, ident)
	case ^ast.Pointer_Type:
		return path_of_member(node.elem, ident)
	case ^ast.Multi_Pointer_Type:
		return path_of_member(node.elem, ident)
	case ^ast.Map_Type:
		return path_of_member(node.value, ident)
	}
	return ""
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
	operand, _ := operand_of_expression(session, file, expression)
	return operand.type
}

operand_of_expression :: proc(session: ^Session, file: ^syntax.File, expression: ^ast.Node) -> (operand: Operand, ok: bool) {
	in_program := file_in_program(program_of(session), file)
	if in_program == nil {
		return
	}
	finding := in_program.package_.memo[expression]
	if finding == nil {
		return
	}
	return single_value(session.program, operand_of_finding(finding)), true
}

expected_of_expression :: proc(session: ^Session, file: ^syntax.File, expression: ^ast.Node) -> ^Type {
	in_program := file_in_program(program_of(session), file)
	if in_program == nil {
		return nil
	}
	finding := in_program.package_.memo[expression]
	return finding.expected if finding != nil else nil
}

collection_folder :: proc(session: ^Session, name: string) -> string {
	for collection in program_of(session).settings.collections {
		if collection.name == name {
			return collection.path
		}
	}
	return ""
}

result_type :: proc(session: ^Session, file: ^syntax.File, literal: ^ast.Proc_Lit, index: int) -> ^Type {
	signature := base_type(type_of_expression(session, file, literal))
	if signature == nil {
		return nil
	}
	procedure, is_procedure := signature.variant.(Procedure)
	if !is_procedure {
		return nil
	}
	types := result_types_of(program_of(session), &procedure)
	return types[index] if index < len(types) else nil
}

group_of_call :: proc(session: ^Session, file: ^syntax.File, call: ^ast.Call_Expr) -> ^Symbol {
	in_program := file_in_program(program_of(session), file)
	if in_program == nil {
		return nil
	}
	resolution, is_resolved := in_program.package_.calls[call]
	return resolution.group if is_resolved else nil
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
