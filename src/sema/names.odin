package sema

import "../syntax"
import "core:odin/ast"
import "core:strings"

name_in_the_way :: proc(session: ^Session, file: ^syntax.File, offset: int, name: string) -> ^Symbol {
	place, is_found := visit_place(session, file, offset)
	if !is_found {
		return nil
	}
	c := place.v.c
	start := place.v.innermost
	if statement := switch_that_declares(place.path); statement != nil {
		if symbol := name_in_clauses(session, file, statement, offset, name); symbol != nil {
			return symbol
		}
	}
	for scope := start; scope != nil && scope.kind != .File; scope = scope.parent {
		declared: ^Symbol
		for symbol in scope.symbols {
			if symbol.ident != nil && symbol.ident.pos.offset == offset {
				declared = symbol
			}
		}
		if declared == nil {
			continue
		}
		for symbol in scope.symbols {
			if symbol.name == name {
				return symbol
			}
		}
		if declared.kind == .Label {
			for symbol in loop_variables(scope, declared.node) {
				if symbol.name == name {
					return symbol
				}
			}
		}
		if .Polymorphic not_in declared.flags {
			break
		}
	}
	c.owner = place.file.package_
	return find_name(c, start, name, offset)
}

@(private = "file")
switch_that_declares :: proc(path: []^ast.Node) -> ^ast.Type_Switch_Stmt {
	if len(path) < 3 {
		return nil
	}
	tag := path[len(path) - 2].derived.(^ast.Assign_Stmt) or_else nil
	statement := path[len(path) - 3].derived.(^ast.Type_Switch_Stmt) or_else nil
	is_declared := tag != nil && statement != nil && len(tag.lhs) > 0 && tag.lhs[0] == path[len(path) - 1]
	return statement if is_declared else nil
}

@(private = "file")
name_in_clauses :: proc(session: ^Session, file: ^syntax.File, statement: ^ast.Type_Switch_Stmt, offset: int, name: string) -> ^Symbol {
	place := visit_range(session, file, offset, statement.end.offset) or_else {}
	if place.file == nil || statement.body == nil {
		return nil
	}
	for clause in statements_of(statement.body) {
		scope := place.file.package_.scopes[clause]
		if scope == nil {
			continue
		}
		for symbol in scope.symbols {
			if symbol.name == name {
				return symbol
			}
		}
	}
	return nil
}

@(private = "file")
loop_variables :: proc(scope: ^Scope, node: ^ast.Node) -> []^Symbol {
	body: ^ast.Stmt
	#partial switch loop in node.derived {
	case ^ast.Range_Stmt:
		body = loop.body
	case ^ast.Unroll_Range_Stmt:
		body = loop.body
	}
	inner := scope.file.package_.scopes[body] if body != nil else nil
	count := 0
	for inner != nil && count < len(inner.symbols) && inner.symbols[count].node == node {
		count += 1
	}
	return inner.symbols[:count] if count > 0 else nil
}

declaration_in_file :: proc(session: ^Session, file: ^syntax.File, name: string, only_of_package := false) -> (offset: int, ok: bool) {
	in_program := file_in_program(program_of(session), file)
	if in_program == nil {
		return
	}
	for declaration in in_program.table.all {
		if declaration.name != name {
			continue
		}
		if only_of_package && (is_import(declaration.node) || declaration.visibility == .File) {
			continue
		}
		return declaration.offset, true
	}
	return
}

times_declared :: proc(file: ^syntax.File, name: string) -> (times: int) {
	declarations: Declarations
	collect_declarations(&declarations, file, context.temp_allocator)
	for declaration in declarations.all {
		if declaration.name == name && !is_import(declaration.node) {
			times += 1
		}
	}
	return
}

is_declared_publicly :: proc(file: ^syntax.File, name: string) -> bool {
	declarations: Declarations
	collect_declarations(&declarations, file, context.temp_allocator)
	for declaration in declarations.all {
		if declaration.name == name && declaration.visibility == .Public && !is_import(declaration.node) {
			return true
		}
	}
	return false
}

@(private = "file")
is_import :: proc(node: ^ast.Stmt) -> bool {
	#partial switch _ in node.derived {
	case ^ast.Import_Decl, ^ast.Foreign_Import_Decl:
		return true
	}
	return false
}

member_named :: proc(session: ^Session, type: ^Type, name: string) -> ^Symbol {
	for member in members_of(session, type, context.temp_allocator) {
		if member.symbol.name == name && (member.symbol.kind == .Field || .Enum_Value in member.symbol.flags) {
			return member.symbol
		}
	}
	return nil
}

Link :: enum u8 {
	None,
	Named,
	Follows_Name,
	Unknown,
}

link_of :: proc(symbol: ^Symbol, allocator := context.allocator) -> (link: Link, name: string) {
	if symbol.node == nil || symbol.kind != .Procedure && symbol.kind != .Variable {
		return
	}
	declaration, is_value := symbol.node.derived.(^ast.Value_Decl)
	if !is_value {
		return
	}
	_, is_exported := attribute_value(declaration.attributes[:], "export")
	if symbol.foreign_block == nil && !is_exported {
		return
	}
	if _, is_named := attribute_value(declaration.attributes[:], "link_name"); is_named {
		return .Named, ""
	}
	for part in ([]string{"link_prefix", "link_suffix"}) {
		if _, is_set := attribute_value(declaration.attributes[:], part); is_set {
			return .Unknown, ""
		}
	}
	prefix, suffix: string
	if symbol.foreign_block != nil {
		is_known: bool
		if prefix, is_known = text_attribute(symbol.foreign_block, "link_prefix"); !is_known {
			return .Unknown, ""
		}
		if suffix, is_known = text_attribute(symbol.foreign_block, "link_suffix"); !is_known {
			return .Unknown, ""
		}
	}
	if len(declaration.names) != 1 {
		return .Unknown, ""
	}
	return .Follows_Name, strings.concatenate({prefix, symbol.name, suffix}, allocator)
}

@(private = "file")
text_attribute :: proc(block: ^ast.Foreign_Block_Decl, name: string) -> (text: string, is_known: bool) {
	value, is_set := attribute_value(block.attributes[:], name)
	if !is_set {
		return "", true
	}
	literal := node_as(value, ^ast.Basic_Lit) or_return
	return strings.trim(literal.tok.text, "\"`"), true
}
