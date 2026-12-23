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
	if ident == nil || len(path) < 2 || is_no_use(path[len(path) - 2], ident) {
		return
	}
	return exposure_of(c, scope_of_path(in_program, path), ident, allocator)
}

Exposed_Name :: struct {
	using exposure: Exposure,
	is_hidden:      bool,
}

exposures_in :: proc(session: ^Session, file: ^syntax.File, declaration: ^ast.Node, allocator := context.allocator) -> []Exposed_Name {
	place, is_found := visit_range(session, file, declaration.pos.offset, declaration.end.offset)
	if !is_found {
		return nil
	}

	Search :: struct {
		place: ^Place,
		path:  [dynamic]^ast.Node,
		found: [dynamic]Exposed_Name,
	}
	search := Search {
		place = &place,
		path  = make([dynamic]^ast.Node, context.temp_allocator),
		found = make([dynamic]Exposed_Name, allocator),
	}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil {
				pop(&search.path)
				return nil
			}
			if ident, is_ident := node.derived.(^ast.Ident); is_ident && len(search.path) > 0 {
				c, file := search.place.v.c, search.place.file
				if !is_no_use(search.path[len(search.path) - 1], ident) || is_enum_index(file, search.path[len(search.path) - 1], ident) {
					scope := scope_of_path(file, search.path[:])
					if exposure, is_exposed := exposure_of(c, scope, ident, search.found.allocator); is_exposed {
						append(&search.found, Exposed_Name{exposure, is_root_hidden(c, file, scope, exposure)})
					}
				}
			}
			append(&search.path, node)
			return visitor
		},
	}
	syntax.walk_with_bodies(&visitor, file, declaration, bodies_of(place.file.package_))
	return search.found[:] if !place.v.c.is_aborted else nil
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
is_no_use :: proc(parent: ^ast.Node, ident: ^ast.Ident) -> bool {
	#partial switch node in parent.derived {
	case ^ast.Selector_Expr:
		return node.field == ident
	case ^ast.Implicit_Selector_Expr:
		return true
	case ^ast.Field_Value:
		return node.field == ident
	case ^ast.Value_Decl:
		return is_among(node.names, ident)
	case ^ast.Field:
		return is_among(node.names, ident)
	case ^ast.Range_Stmt:
		return is_among(node.vals, ident)
	case ^ast.Assign_Stmt:
		return node.op.kind == .In && is_among(node.lhs, ident)
	}
	return false
}

@(private = "file")
is_enum_index :: proc(file: ^Package_File, parent: ^ast.Node, ident: ^ast.Ident) -> bool {
	if _, is_pair := parent.derived.(^ast.Field_Value); !is_pair {
		return false
	}
	finding := file.package_.memo[ident]
	return finding != nil && finding.symbol != nil && .Enum_Value in finding.symbol.flags
}

@(private = "file")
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

@(private = "file")
is_among :: proc(expressions: []^ast.Expr, ident: ^ast.Ident) -> bool {
	for expression in expressions {
		if expression == ident {
			return true
		}
	}
	return false
}
