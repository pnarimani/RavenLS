package sema

import "core:odin/ast"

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
		standing.path = file.file.path if declaration.visibility == .File else ""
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
