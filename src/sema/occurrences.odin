package sema

import "../index"
import "../syntax"
import "core:odin/ast"
import "core:slice"
import "core:strings"

Occurrence :: struct {
	start, end: int,
	symbol:     ^Symbol,
	written:    ^Symbol,
	path:       []^ast.Node,
}

occurrences_of :: proc(session: ^Session, file: ^syntax.File, word: string, allocator := context.allocator) -> []Occurrence {
	offsets := make([dynamic]int, context.temp_allocator)
	for start := index.next_word(file.text, word, 0); start >= 0; start = index.next_word(file.text, word, start + len(word)) {
		append(&offsets, start)
	}
	return occurrences_at(session, file, offsets[:], allocator)
}

occurrence_at :: proc(session: ^Session, file: ^syntax.File, offset: int, allocator := context.allocator) -> (occurrence: Occurrence, ok: bool) {
	start := offset
	for start > 0 && index.is_word_byte(file.text[start - 1]) {
		start -= 1
	}
	for found in occurrences_at(session, file, {start}, allocator) {
		if found.start <= offset && offset <= found.end {
			return found, true
		}
	}
	return
}

@(private = "file")
Occurrence_Search :: struct {
	c:       ^Program,
	file:    ^Package_File,
	text:    string,
	offsets: []int,
	path:    [dynamic]^ast.Node,
	found:   [dynamic]Occurrence,
}

@(private = "file")
occurrences_at :: proc(session: ^Session, file: ^syntax.File, offsets: []int, allocator := context.allocator) -> []Occurrence {
	if len(offsets) == 0 {
		return nil
	}
	c := program_of(session)
	in_program := file_in_program(c, file)
	if in_program == nil || is_cancelled(c) {
		return nil
	}
	c.owner = in_program.package_
	visit := Visit {
		c       = c,
		span    = {offsets[0], offsets[len(offsets) - 1]},
		offsets = offsets,
	}
	tree := syntax.tree(file)
	visit_declarations(&visit, in_program, tree.decls[:])
	if c.is_aborted {
		return nil
	}
	search := Occurrence_Search {
		c       = c,
		file    = in_program,
		text    = file.text,
		offsets = offsets,
		path    = make([dynamic]^ast.Node, 0, 32, context.temp_allocator),
		found   = make([dynamic]Occurrence, allocator),
	}
	add_imports(&search)
	visitor := ast.Visitor{visit_occurrence, &search}
	for declaration in tree.decls {
		syntax.walk_with_bodies(&visitor, file, declaration, bodies_of(in_program.package_))
	}
	slice.stable_sort_by(search.found[:], proc(a, b: Occurrence) -> bool {
		return a.start < b.start
	})
	return slice.unique_proc(search.found[:], proc(a, b: Occurrence) -> bool {
		return a.start == b.start
	})
}

@(private = "file")
add_imports :: proc(search: ^Occurrence_Search) {
	for declaration, i in search.file.table.all {
		node, is_import := declaration.node.derived.(^ast.Import_Decl)
		if !is_import {
			continue
		}
		token := node.name if node.name.text != "" else node.relpath
		start, end := token.pos.offset, token.pos.offset + len(token.text)
		if !is_any_within(search.offsets, start, end) {
			continue
		}
		symbol := symbol_of_declaration(search.c, search.file, i)
		path := make([]^ast.Node, 1, search.found.allocator)
		path[0] = node
		append(&search.found, Occurrence{start, end, symbol, symbol, path})
	}
}

@(private = "file")
visit_occurrence :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	search := (^Occurrence_Search)(visitor.data)
	if node == nil {
		pop(&search.path)
		return nil
	}
	start, end := syntax.extent_of(node)
	if !is_any_within(search.offsets, start, end) {
		return nil
	}
	append(&search.path, node)
	ident, is_ident := node.derived.(^ast.Ident)
	if !is_ident {
		return visitor
	}
	if !strings.has_prefix(search.text[start:], ident.name) {
		pop(&search.path)
		return nil
	}
	symbol := symbol_of_node(search.c, search.file, ident)
	group := group_called_by(search)
	append(
		&search.found,
		Occurrence {
			start = ident.pos.offset,
			end = ident.pos.offset + len(ident.name),
			symbol = symbol,
			written = group if group != nil else symbol,
			path = slice.clone(search.path[:], search.found.allocator),
		},
	)
	return visitor
}

@(private = "file")
group_called_by :: proc(search: ^Occurrence_Search) -> ^Symbol {
	callee: ^ast.Node = search.path[len(search.path) - 1]
	#reverse for node in search.path[:len(search.path) - 1] {
		#partial switch parent in node.derived {
		case ^ast.Selector_Expr:
			if parent.field != callee {
				return nil
			}
			callee = parent
		case ^ast.Paren_Expr:
			callee = parent
		case ^ast.Call_Expr:
			call := search.file.package_.calls[parent]
			return call.group if parent.expr == callee && call != nil else nil
		case ^ast.Selector_Call_Expr:
			call := search.file.package_.calls[parent.call]
			return call.group if parent.expr == callee && call != nil else nil
		case:
			return nil
		}
	}
	return nil
}

@(private)
is_any_within :: proc(offsets: []int, start, end: int) -> bool {
	next, _ := slice.binary_search(offsets, start)
	return next < len(offsets) && offsets[next] <= end
}
