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
	if ident == nil || role_of(in_program, path) != .Use {
		return
	}
	return exposure_of(c, scope_of_path(in_program, path), ident, allocator)
}

is_in_doubt :: proc(session: ^Session, file: ^syntax.File, path: []^ast.Node) -> bool {
	c := program_of(session)
	in_program := file_in_program(c, file)
	ident := syntax.ident_of_path(path)
	if in_program == nil || ident == nil || role_of(in_program, path) != .Use {
		return false
	}
	is_outside := false
	inner: ^Scope
	for scope := scope_of_path(in_program, path); scope != nil && scope.kind != .File; inner, scope = scope, scope.parent {
		symbol, found_in := locate_in_scope(c, scope, ident.name, ident.pos.offset, is_outside || encloses_signature(scope, inner))
		if symbol != nil && found_in == nil {
			return false
		}
		#reverse for &used in scope.usings {
			if &used == found_in {
				return false
			}
			if ident.pos.offset < used.visible_from {
				continue
			}
			brought := Operand{mode = .Variable, type = type_of_symbol(c, used.symbol)} if used.symbol != nil else check_value(c, scope, used.expression)
			if !brings_known_names(session, brought) {
				return true
			}
		}
		is_outside ||= leaves_procedure(scope, inner, ident.pos.offset)
	}
	return false
}

brings_known_names :: proc(session: ^Session, brought: Operand) -> bool {
	c := program_of(session)
	#partial switch brought.mode {
	case .Import:
		return brought.symbol.imported != nil
	case .Type:
		return enum_behind(brought.type) != nil
	case .Variable, .Value, .Constant:
		visited := make([dynamic]^Type, context.temp_allocator)
		return has_known_fields(c, brought.type, 0, &visited)
	}
	return false
}

@(private = "file")
has_known_fields :: proc(c: ^Program, type: ^Type, depth: int, visited: ^[dynamic]^Type) -> bool {
	base := base_type(dereferenced(type))
	if base == nil || depth > MAX_USING_DEPTH {
		return false
	}
	#partial switch _ in base.variant {
	case Struct, Bit_Field:
	case Array, Enumerated_Array:
		return depth > 0
	case:
		return false
	}
	for field in fields_of(c, base) {
		if .Using not_in field.flags {
			continue
		}
		if used := type_of_symbol(c, field); is_first_visit(visited, used) && !has_known_fields(c, used, depth + 1, visited) {
			return false
		}
	}
	return true
}

path_to_member :: proc(session: ^Session, type: ^Type, name: string, allocator := context.allocator) -> []^Symbol {
	path := make([dynamic]^Symbol, allocator)
	find_path_to_member(program_of(session), type, name, &path)
	return path[:]
}

@(private)
exposure_of :: proc(c: ^Program, scope: ^Scope, ident: ^ast.Ident, allocator := context.allocator) -> (exposure: Exposure, ok: bool) {
	is_outside := false
	inner: ^Scope
	for current := scope; current != nil && current.kind != .File; inner, current = current, current.parent {
		symbol, used := locate_in_scope(c, current, ident.name, ident.pos.offset, is_outside || encloses_signature(current, inner))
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
		is_outside ||= leaves_procedure(current, inner, ident.pos.offset)
	}
	return
}

@(private = "file")
find_path_to_member :: proc(c: ^Program, type: ^Type, name: string, path: ^[dynamic]^Symbol) -> bool {
	visited := make([dynamic]^Type, context.temp_allocator)
	return extend_path_to_member(c, type, name, path, &visited)
}

@(private = "file")
extend_path_to_member :: proc(c: ^Program, type: ^Type, name: string, path: ^[dynamic]^Symbol, visited: ^[dynamic]^Type) -> bool {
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
		if .Using not_in field.flags {
			continue
		}
		if used := type_of_symbol(c, field); is_first_visit(visited, used) {
			append(path, field)
			if extend_path_to_member(c, used, name, path, visited) {
				return true
			}
			pop(path)
		}
	}
	return len(path) > 0 && find_component(c, type, name) != nil
}

@(private)
is_root_hidden :: proc(c: ^Program, file: ^Package_File, scope: ^Scope, exposure: Exposure) -> bool {
	if exposure.variable != nil {
		return find_name(c, scope, exposure.variable.name, exposure.name.pos.offset) != exposure.variable
	}
	root := exposure.expression
	for {
		#partial switch node in root.derived {
		case ^ast.Selector_Expr:
			root = node.expr
			continue
		case ^ast.Paren_Expr:
			root = node.expr
			continue
		case ^ast.Deref_Expr:
			root = node.expr
			continue
		case ^ast.Ident:
			finding := file.package_.memo[node]
			return finding == nil || find_name(c, scope, node.name, exposure.name.pos.offset) != finding.symbol
		}
		return true
	}
}
