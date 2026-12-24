package refactor

import "../syntax"
import "core:odin/ast"
import "core:strings"

Selection :: struct {
	start, end: int,
	is_cursor:  bool,
	path:       []^ast.Node,
	expression: int,
	statements: []^ast.Stmt,
	list_at:    int,
	reason:     string,
}

@(private)
NO_EXPRESSION :: -1

select :: proc(file: ^syntax.File, start, end: int) -> (selection: Selection) {
	selection.start, selection.end = trimmed(file, start, end)
	selection.expression = NO_EXPRESSION
	selection.list_at = -1
	selection.is_cursor = start == end
	if !selection.is_cursor && selection.start == selection.end {
		selection.reason = "there is no code in the selection"
		return
	}
	if selection.is_cursor {
		selection.path = syntax.path_at(file, start)
		find_statements(file, &selection)
		return
	}
	selection.path = path_around(file, selection.start, selection.end)
	for node, i in selection.path {
		if first, last := syntax.extent_of(node); first == selection.start && last == selection.end && is_expression(node) {
			selection.expression = i
			break
		}
	}
	find_statements(file, &selection)
	if selection.expression >= 0 || len(selection.statements) > 0 {
		return
	}
	selection.reason = "the selection covers only a part of a statement"
	#reverse for node in selection.path {
		if is_expression(node) {
			selection.reason = "the selection covers only a part of an expression"
			break
		}
	}
	return
}

trimmed :: proc(file: ^syntax.File, start, end: int) -> (first, last: int) {
	code := file.text
	first, last = clamp(start, 0, len(code)), clamp(end, 0, len(code))
	for first < last {
		rest := code[first:last]
		switch {
		case is_blank(rest[0]):
			first += 1
		case strings.has_prefix(rest, "//"):
			newline := strings.index_byte(rest, '\n')
			first = first + newline if newline >= 0 else last
		case strings.has_prefix(rest, "/*"):
			close := strings.index(rest, "*/")
			first = first + close + 2 if close >= 0 else last
		case:
			return first, without_trailing(file, first, last)
		}
	}
	return
}

@(private = "file")
without_trailing :: proc(file: ^syntax.File, first, end: int) -> (last: int) {
	last = end
	groups := syntax.tree(file).comments[:]
	for last > first {
		if is_blank(file.text[last - 1]) {
			last -= 1
			continue
		}
		comment_start := comment_around(groups, last - 1)
		if comment_start < first {
			return
		}
		last = comment_start
	}
	return
}

@(private = "file")
comment_around :: proc(groups: []^ast.Comment_Group, offset: int) -> int {
	low, high := 0, len(groups)
	for low < high {
		middle := (low + high) / 2
		if groups[middle].pos.offset <= offset {
			low = middle + 1
		} else {
			high = middle
		}
	}
	if low > 0 {
		for comment in groups[low - 1].list {
			if comment.pos.offset <= offset && offset < comment.pos.offset + len(comment.text) {
				return comment.pos.offset
			}
		}
	}
	return -1
}

@(private = "file")
is_blank :: proc(character: byte) -> bool {
	switch character {
	case ' ', '\t', '\r', '\n', ';', ',':
		return true
	}
	return false
}

path_around :: proc(file: ^syntax.File, start, end: int, allocator := context.allocator) -> []^ast.Node {
	Search :: struct {
		start, end: int,
		depth:      int,
		deepest:    int,
		stack:      [dynamic]^ast.Node,
		path:       [dynamic]^ast.Node,
	}
	search := Search {
		start = start,
		end   = end,
		stack = make([dynamic]^ast.Node, context.temp_allocator),
		path  = make([dynamic]^ast.Node, allocator),
	}
	visitor := ast.Visitor {
		data = &search,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			search := (^Search)(visitor.data)
			if node == nil {
				pop(&search.stack)
				return nil
			}
			first, last := syntax.extent_of(node)
			if first > search.start || last < search.end {
				return nil
			}
			append(&search.stack, node)
			if len(search.stack) > search.deepest {
				search.deepest = len(search.stack)
				clear(&search.path)
				append(&search.path, ..search.stack[:])
			}
			return visitor
		},
	}
	for declaration in syntax.tree(file).decls {
		syntax.walk_with_bodies(&visitor, file, declaration, syntax.PARSE_AGAIN)
	}
	return search.path[:]
}

statements_of :: proc(node: ^ast.Node) -> []^ast.Stmt {
	#partial switch value in node.derived {
	case ^ast.Block_Stmt:
		if !value.uses_do {
			return value.stmts
		}
	case ^ast.Case_Clause:
		return value.body
	}
	return nil
}

@(private = "file")
find_statements :: proc(file: ^syntax.File, selection: ^Selection) {
	#reverse for node, i in selection.path {
		list := statements_of(node)
		if list == nil {
			if i > 0 {
				continue
			}
			list = syntax.tree(file).decls[:]
		}
		first, last := -1, -1
		for statement, index in list {
			from, to := syntax.extent_of(statement)
			if to < selection.start || from > selection.end || !selection.is_cursor && (to <= selection.start || from >= selection.end) {
				continue
			}
			first = index if first < 0 else first
			last = index
			if selection.is_cursor {
				break
			}
		}
		if first < 0 {
			continue
		}
		from, _ := syntax.extent_of(list[first])
		_, to := syntax.extent_of(list[last])
		if selection.is_cursor || from == selection.start && to == selection.end {
			selection.statements = list[first:last + 1]
			selection.list_at = i
		}
		return
	}
}

is_expression :: proc(node: ^ast.Node) -> bool {
	#partial switch _ in node.derived {
	case ^ast.Ident, ^ast.Implicit, ^ast.Undef, ^ast.Basic_Lit, ^ast.Basic_Directive, ^ast.Ellipsis, ^ast.Proc_Lit, ^ast.Comp_Lit, ^ast.Tag_Expr, ^ast.Unary_Expr, ^ast.Binary_Expr, ^ast.Paren_Expr, ^ast.Selector_Expr, ^ast.Implicit_Selector_Expr, ^ast.Selector_Call_Expr, ^ast.Index_Expr, ^ast.Deref_Expr, ^ast.Slice_Expr, ^ast.Matrix_Index_Expr, ^ast.Call_Expr, ^ast.Field_Value, ^ast.Ternary_If_Expr, ^ast.Ternary_When_Expr, ^ast.Or_Else_Expr, ^ast.Or_Return_Expr, ^ast.Or_Branch_Expr, ^ast.Type_Assertion, ^ast.Type_Cast, ^ast.Auto_Cast, ^ast.Proc_Group, ^ast.Typeid_Type, ^ast.Helper_Type, ^ast.Distinct_Type, ^ast.Poly_Type, ^ast.Proc_Type, ^ast.Pointer_Type, ^ast.Multi_Pointer_Type, ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Fixed_Capacity_Dynamic_Array_Type, ^ast.Struct_Type, ^ast.Union_Type, ^ast.Enum_Type, ^ast.Bit_Set_Type, ^ast.Map_Type, ^ast.Relative_Type, ^ast.Matrix_Type, ^ast.Bit_Field_Type:
		return true
	}
	return false
}
