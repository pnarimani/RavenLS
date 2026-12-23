package sema

import "../syntax"
import "core:odin/ast"
import "core:slice"

Use :: struct {
	start:  int,
	symbol: ^Symbol,
	path:   []^ast.Node,
}

uses_at :: proc(session: ^Session, file: ^syntax.File, name: string, offsets: []int, allocator := context.allocator) -> []Use {
	if len(offsets) == 0 {
		return nil
	}
	c := program_of(session)
	in_program := file_in_program(c, file)
	if in_program == nil || is_cancelled(c) {
		return nil
	}
	c.owner = in_program.package_

	Search :: struct {
		file:    ^Package_File,
		name:    string,
		offsets: []int,
		path:    [dynamic]^ast.Node,
		uses:    [dynamic]Use,
	}
	search := Search {
		file    = in_program,
		name    = name,
		offsets = offsets,
		path    = make([dynamic]^ast.Node, 0, 32, context.temp_allocator),
		uses    = make([dynamic]Use, 0, len(offsets), allocator),
	}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil {
				pop(&search.path)
				return nil
			}
			start, end := syntax.extent_of(node)
			if !is_any_within(search.offsets, start, end) {
				return nil
			}
			append(&search.path, node)
			if ident, is_ident := node.derived.(^ast.Ident); is_ident && ident.name == search.name {
				symbol := group_of_path(search.file, search.path[:])
				if symbol == nil {
					symbol = symbol_of_node(nil, search.file, ident)
				}
				append(&search.uses, Use{ident.pos.offset, symbol, slice.clone(search.path[:], search.uses.allocator)})
			}
			return visitor
		},
	}

	visit := Visit {
		c       = c,
		span    = {offsets[0], offsets[len(offsets) - 1]},
		offsets = offsets,
	}
	declarations := syntax.tree(file).decls[:]
	visit_declarations(&visit, in_program, declarations)
	if c.is_aborted {
		return nil
	}
	for declaration in declarations {
		syntax.walk_with_bodies(&visitor, file, declaration, bodies_of(in_program.package_))
	}
	slice.stable_sort_by(search.uses[:], proc(a, b: Use) -> bool {
		return a.start < b.start
	})
	return slice.unique_proc(search.uses[:], proc(a, b: Use) -> bool {
		return a.start == b.start
	})
}

@(private)
is_any_within :: proc(offsets: []int, start, end: int) -> bool {
	next, _ := slice.binary_search(offsets, start)
	return next < len(offsets) && offsets[next] <= end
}
