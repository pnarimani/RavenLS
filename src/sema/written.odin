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
	return symbol_of_node(reading.c, reading.in_program, node)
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

import_declared :: proc(reading: Reading, node: ^ast.Import_Decl) -> ^Symbol {
	for declaration, i in reading.in_program.table.all {
		if declaration.node == &node.node {
			return symbol_of_declaration(reading.c, reading.in_program, i)
		}
	}
	return nil
}
