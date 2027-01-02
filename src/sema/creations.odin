package sema

import "../syntax"
import "../trace"
import "core:odin/ast"

Creation :: struct {
	start, end: int,
	type:       ^Symbol,
}

struct_of :: proc(session: ^Session, symbol: ^Symbol) -> (declared: ^Symbol, ok: bool) {
	if symbol == nil || symbol.kind != .Type {
		return
	}
	return struct_named(type_of(session, symbol))
}

@(private = "file")
struct_named :: proc(type: ^Type) -> (declared: ^Symbol, ok: bool) {
	if type == nil {
		return
	}
	named := type.variant.(Named) or_return
	base := base_type(type)
	if base == nil {
		return
	}
	_ = base.variant.(Struct) or_return
	declared = named.origin if named.origin != nil else named.symbol
	return declared, declared != nil
}

@(private = "file")
Creation_Search :: struct {
	c:       ^Program,
	file:    ^Package_File,
	offsets: []int,
	found:   [dynamic]Creation,
}

creations_in :: proc(session: ^Session, file: ^syntax.File, offsets: []int, allocator := context.allocator) -> []Creation {
	trace.zone("sema: creations in file", file.path)
	if len(offsets) == 0 {
		return nil
	}
	c := program_of(session)
	c.is_aborted = false
	c.is_too_deep = false
	c.steps = 0
	in_program := file_in_program(c, file)
	if in_program == nil || is_cancelled(c) {
		return nil
	}
	c.owner = in_program.package_
	visit := Visit{c = c, span = {0, offsets[len(offsets) - 1]}, offsets = offsets}
	visit_declarations(&visit, in_program, syntax.tree(file).decls[:])
	search := Creation_Search{c, in_program, offsets, make([dynamic]Creation, allocator)}
	visitor := ast.Visitor{visit_creation, &search}
	for declaration in syntax.tree(file).decls {
		syntax.walk_with_bodies(&visitor, file, declaration, bodies_of(in_program.package_))
	}
	return search.found[:]
}

@(private = "file")
visit_creation :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	if node == nil {
		return nil
	}
	search := (^Creation_Search)(visitor.data)
	start, end := syntax.extent_of(node)
	if !is_any_within(search.offsets, start, end) {
		return nil
	}
	#partial switch creating in node.derived {
	case ^ast.Foreign_Block_Decl:
		return nil
	case ^ast.Comp_Lit:
		add_literal(search, creating)
	case ^ast.Value_Decl:
		if creating.is_mutable && is_left_empty(creating.values) {
			for name in creating.names {
				add_name(search, name)
			}
		}
	case ^ast.Proc_Lit:
		add_results(search, creating)
	}
	return visitor
}

@(private = "file")
is_left_empty :: proc(values: []^ast.Expr) -> bool {
	for value in values {
		if _, is_undefined := value.derived.(^ast.Undef); !is_undefined {
			return false
		}
	}
	return true
}

@(private = "file")
add_literal :: proc(search: ^Creation_Search, literal: ^ast.Comp_Lit) {
	finding := search.file.package_.memo[literal]
	if finding == nil {
		return
	}
	type := finding.type
	if base := base_type(type); base != nil && len(literal.elems) > 0 {
		if _, is_union := base.variant.(Union); is_union {
			if variants := variants_of(search.c, &base.variant.(Union)); len(variants) == 1 {
				type = variants[0]
			}
		}
	}
	declared, is_struct := struct_named(type)
	if !is_struct {
		return
	}
	if literal.type != nil {
		start, end := syntax.extent_of(literal.type)
		append(&search.found, Creation{start, end, declared})
	} else {
		append(&search.found, Creation{literal.open.offset, literal.open.offset + 1, declared})
	}
}

@(private = "file")
add_name :: proc(search: ^Creation_Search, name: ^ast.Expr) {
	ident, is_ident := name.derived.(^ast.Ident)
	if !is_ident {
		return
	}
	symbol := symbol_of_node(search.c, search.file, ident)
	if symbol == nil {
		return
	}
	if declared, is_struct := struct_named(type_of_symbol(search.c, symbol)); is_struct {
		append(&search.found, Creation{ident.pos.offset, ident.pos.offset + len(ident.name), declared})
	}
}

@(private = "file")
add_results :: proc(search: ^Creation_Search, literal: ^ast.Proc_Lit) {
	if literal.type == nil || literal.type.results == nil || body_of(search.file.package_, search.file.file, literal) == nil {
		return
	}
	for field in literal.type.results.list {
		if field.default_value != nil {
			continue
		}
		for name in field.names {
			if ident, is_ident := name.derived.(^ast.Ident); is_ident && ident.name != "_" && ident.pos.offset != field.type.pos.offset {
				add_name(search, name)
			}
		}
	}
}
