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
		file = in_program,
		name = name,
		path = make([dynamic]^ast.Node, 0, 32, context.temp_allocator),
		uses = make([dynamic]Use, 0, len(offsets), allocator),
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
			first, _ := slice.binary_search(search.offsets, start)
			if first == len(search.offsets) || search.offsets[first] > end {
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

	next := 0
	declarations := syntax.tree(file).decls[:]
	for &declaration, i in declarations {
		start, end := syntax.extent_of(declaration)
		for next < len(offsets) && offsets[next] < start {
			next += 1
		}
		first := next
		for next < len(offsets) && offsets[next] <= end {
			visit := Visit{c, {offsets[next], offsets[next]}, nil}
			visit_declarations(&visit, in_program, declarations[i:][:1])
			next += 1
		}
		if c.is_aborted {
			return nil
		}
		if first < next {
			search.offsets = offsets[first:next]
			syntax.walk_with_bodies(&visitor, file, declaration, bodies_of(in_program.package_))
		}
	}
	return search.uses[:]
}
