package sema

import "../syntax"
import "core:odin/ast"

Holding :: enum u8 {
	Elsewhere,
	Inside,
	Entry,
}

Storage :: struct {
	holder:     ^Symbol,
	name:       ^ast.Ident,
	is_through: bool,
	is_entry:   bool,
}

holding_of :: proc(session: ^Session, file: ^syntax.File, parent, child: ^ast.Node) -> Holding {
	#partial switch node in parent.derived {
	case ^ast.Paren_Expr:
		return .Inside
	case ^ast.Selector_Expr:
		if node.expr != child || node.field == nil {
			return .Elsewhere
		}
		type := type_of_expression(session, file, child)
		if has_own_fields(type) || holds_its_parts(type) && !passes_pointer(program_of(session), type, node.field.name) {
			return .Inside
		}
	case ^ast.Index_Expr:
		if node.expr != child {
			return .Elsewhere
		}
		type := type_of_expression(session, file, child)
		if holds_its_parts(type) {
			_, is_map := base_type(type).variant.(Map)
			return .Entry if is_map else .Inside
		}
	case ^ast.Matrix_Index_Expr:
		if node.expr == child {
			return .Inside
		}
	case ^ast.Type_Assertion:
		if node.expr == child && is(base_type(type_of_expression(session, file, child)), Union) {
			return .Inside
		}
	}
	return .Elsewhere
}

field_passes_pointer :: proc(session: ^Session, type: ^Type, name: string) -> bool {
	return passes_pointer(program_of(session), type, name)
}

@(private = "file")
has_own_fields :: proc(type: ^Type) -> bool {
	base := base_type(type)
	if base == nil {
		return false
	}
	basic := base.variant.(Basic) or_return
	return basic.name == "any" || basic.families & {.Complex, .Quaternion} != {}
}

storage_of :: proc(session: ^Session, file: ^syntax.File, expression: ^ast.Node) -> (storage: Storage) {
	current := expression
	for current != nil {
		inner: ^ast.Node
		#partial switch node in current.derived {
		case ^ast.Ident:
			root_of(session, file, node, &storage)
			return
		case ^ast.Paren_Expr:
			inner = node.expr
		case ^ast.Selector_Expr:
			if ident, is_ident := node.expr.derived.(^ast.Ident); is_ident {
				if base := symbol_at(session, file, ident); base != nil && base.kind == .Import {
					storage.holder, storage.name = symbol_at(session, file, node.field), node.field
					return
				}
			}
			inner = node.expr
		case ^ast.Index_Expr:
			inner = node.expr
		case ^ast.Matrix_Index_Expr:
			inner = node.expr
		case ^ast.Type_Assertion:
			inner = node.expr
		case ^ast.Slice_Expr:
			inner = node.expr
		case ^ast.Deref_Expr:
			inner = node.expr
		}
		if inner == nil {
			break
		}
		switch holding_of(session, file, current, inner) {
		case .Elsewhere:
			storage.is_through = true
		case .Entry:
			storage.is_entry = true
		case .Inside:
		}
		current = inner
	}
	storage.holder, storage.is_through = nil, true
	return
}

@(private = "file")
symbol_at :: proc(session: ^Session, file: ^syntax.File, ident: ^ast.Ident) -> ^Symbol {
	c := program_of(session)
	in_program := file_in_program(c, file)
	return symbol_of_node(c, in_program, ident) if in_program != nil && ident != nil else nil
}

@(private = "file")
root_of :: proc(session: ^Session, file: ^syntax.File, ident: ^ast.Ident, storage: ^Storage) {
	symbol := symbol_at(session, file, ident)
	if symbol != nil && symbol.kind != .Field {
		storage.holder, storage.name = symbol, ident
		return
	}
	c := program_of(session)
	in_program := file_in_program(c, file)
	if symbol == nil || in_program == nil {
		storage.is_through = true
		return
	}
	path := syntax.path_at(file, ident.pos.offset, context.temp_allocator, bodies_of(in_program.package_))
	for scope := scope_of_path(in_program, path); scope != nil && scope.kind != .File; scope = scope.parent {
		found, used := locate_in_scope(c, scope, ident.name, ident.pos.offset, false)
		if found == nil {
			continue
		}
		if used != nil {
			through_used(session, file, c, used^, ident.name, storage)
			return
		}
		break
	}
	storage.is_through = true
}

@(private = "file")
through_used :: proc(session: ^Session, file: ^syntax.File, c: ^Program, used: Used_Members, name: string, storage: ^Storage) {
	type: ^Type
	if used.symbol != nil {
		storage.holder = used.symbol
		type = type_of_symbol(c, used.symbol)
	} else {
		inner := storage_of(session, file, used.expression)
		storage.holder = inner.holder
		storage.is_through ||= inner.is_through || inner.is_entry
		type = type_of_expression(session, file, used.expression)
	}
	storage.is_through ||= !holds_its_parts(type) || passes_pointer(c, type, name)
}

@(private = "file")
passes_pointer :: proc(c: ^Program, type: ^Type, name: string) -> bool {
	visited := make([dynamic]^Type, context.temp_allocator)
	_, through := path_to_field(c, type, name, 0, &visited)
	return through
}

@(private = "file")
path_to_field :: proc(c: ^Program, type: ^Type, name: string, depth: int, visited: ^[dynamic]^Type) -> (found, through: bool) {
	if depth > MAX_USING_DEPTH {
		return
	}
	fields := fields_of(c, dereferenced(type))
	for field in fields {
		if field.name == name {
			return true, false
		}
	}
	for field in fields {
		if .Using not_in field.flags {
			continue
		}
		used := type_of_symbol(c, field)
		if !is_first_visit(visited, used) {
			continue
		}
		if found, through = path_to_field(c, used, name, depth + 1, visited); found {
			through ||= !holds_its_parts(used)
			return
		}
	}
	return
}
