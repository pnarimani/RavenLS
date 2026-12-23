package sema

import "../syntax"
import "core:odin/ast"

Exposure :: struct {
	name:       ^ast.Ident,
	variable:   ^Symbol,
	expression: ^ast.Expr,
	path:       []^Symbol,
}

exposure_at :: proc(session: ^Session, file: ^syntax.File, offset: int, allocator := context.allocator) -> (exposure: Exposure, ok: bool) {
	c, in_program, path := visited_path(session, file, offset) or_return
	ident := syntax.ident_of_path(path)
	if ident == nil || len(path) < 2 || is_name_of_member(path[len(path) - 2], ident) {
		return
	}
	return exposure_of(c, scope_of_path(in_program, path), ident, allocator)
}

path_to_member :: proc(session: ^Session, type: ^Type, name: string, allocator := context.allocator) -> []^Symbol {
	path := make([dynamic]^Symbol, allocator)
	find_path_to_member(program_of(session), type, name, &path)
	return path[:]
}

@(private = "file")
exposure_of :: proc(c: ^Program, scope: ^Scope, ident: ^ast.Ident, allocator := context.allocator) -> (exposure: Exposure, ok: bool) {
	is_outside := false
	for current := scope; current != nil && current.kind != .File; current = current.parent {
		symbol, used := locate_in_scope(c, current, ident.name, ident.pos.offset, is_outside)
		if symbol != nil {
			if used == nil {
				return
			}
			exposure = {name = ident, variable = used.symbol, expression = used.expression}
			type := type_of_symbol(c, used.symbol) if used.symbol != nil else check_value(c, current, used.expression).type
			path := make([dynamic]^Symbol, allocator)
			if symbol.kind == .Field {
				find_path_to_member(c, type, ident.name, &path)
			}
			exposure.path = path[:]
			return exposure, true
		}
		is_outside ||= current.kind == .Signature
	}
	return
}

@(private = "file")
find_path_to_member :: proc(c: ^Program, type: ^Type, name: string, path: ^[dynamic]^Symbol) -> bool {
	if len(path) > MAX_USING_DEPTH {
		return false
	}
	fields := fields_of(c, dereferenced(type))
	for field in fields {
		if field.name == name {
			return true
		}
	}
	for field in fields {
		if .Using in field.flags {
			append(path, field)
			if find_path_to_member(c, type_of_symbol(c, field), name, path) {
				return true
			}
			pop(path)
		}
	}
	return len(path) > 0 && find_component(c, type, name) != nil
}

@(private = "file")
is_name_of_member :: proc(parent: ^ast.Node, ident: ^ast.Ident) -> bool {
	#partial switch node in parent.derived {
	case ^ast.Selector_Expr:
		return node.field == ident
	case ^ast.Implicit_Selector_Expr:
		return true
	case ^ast.Field_Value:
		return node.field == ident
	}
	return false
}
