package syntax

import "core:odin/ast"
import "core:slice"

path_at :: proc(file: ^File, offset: int, allocator := context.allocator, bodies := PARSE_AGAIN) -> []^ast.Node {
	Search :: struct {
		offset: int,
		depth:  int,
		path:   [dynamic]^ast.Node,
	}

	visit :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
		search := (^Search)(visitor.data)
		if node == nil {
			search.depth -= 1
			return nil
		}
		if !touches(node, search.offset) {
			return nil
		}
		has_neighbour := len(search.path) > search.depth
		if has_neighbour && node.pos.offset == search.offset && is_missing(node) {
			return nil
		}
		resize(&search.path, search.depth)
		append(&search.path, node)
		search.depth += 1
		return visitor
	}

	search := Search {
		offset = offset,
		path   = make([dynamic]^ast.Node, 0, 16, allocator),
	}
	visitor := ast.Visitor{visit, &search}
	for declaration in tree(file).decls {
		walk_with_bodies(&visitor, file, declaration, bodies)
	}
	return search.path[:]
}

ident_at :: proc(file: ^File, offset: int) -> ^ast.Ident {
	return ident_of_path(path_at(file, offset, context.temp_allocator))
}

ident_of_path :: proc(path: []^ast.Node) -> ^ast.Ident {
	if len(path) == 0 {
		return nil
	}
	ident, _ := path[len(path) - 1].derived.(^ast.Ident)
	return ident
}

source_of :: proc(file: ^File, node: ^ast.Node) -> string {
	start, end := extent_of(node)
	return file.text[start:end]
}

extent_of :: proc(node: ^ast.Node) -> (start, end: int) {
	return first_offset(node), last_offset(node)
}

holds_any :: proc(node: ^ast.Node, sorted_offsets: []int) -> bool {
	start, end := extent_of(node)
	at, _ := slice.binary_search(sorted_offsets, start)
	return at < len(sorted_offsets) && sorted_offsets[at] <= end
}

@(private = "file")
is_missing :: proc(node: ^ast.Node) -> bool {
	ident, is_ident := node.derived.(^ast.Ident)
	return node.pos.offset == node.end.offset || is_ident && ident.name == ""
}

@(private = "file")
touches :: proc(node: ^ast.Node, offset: int) -> bool {
	return first_offset(node) <= offset && offset <= last_offset(node)
}

last_offset :: proc(node: ^ast.Node) -> int {
	if node == nil {
		return 0
	}
	last := node.end.offset
	#partial switch value in node.derived {
	case ^ast.Value_Decl:
		if len(value.values) > 0 {
			return max(last, last_offset(value.values[len(value.values) - 1]))
		}
	case ^ast.Case_Clause:
		if len(value.body) > 0 {
			return max(last, last_offset(value.body[len(value.body) - 1]))
		}
	case ^ast.Branch_Stmt:
		if value.label == nil {
			return max(last, node.pos.offset + len(value.tok.text))
		}
	case ^ast.Block_Stmt:
		if value.uses_do && len(value.stmts) > 0 {
			return max(last, last_offset(value.stmts[len(value.stmts) - 1]))
		}
	case ^ast.If_Stmt:
		return max(last, last_offset(value.else_stmt if value.else_stmt != nil else value.body))
	case ^ast.When_Stmt:
		return max(last, last_offset(value.else_stmt if value.else_stmt != nil else value.body))
	case ^ast.For_Stmt:
		return max(last, last_offset(value.body))
	case ^ast.Range_Stmt:
		return max(last, last_offset(value.body))
	case ^ast.Typeid_Type:
		return max(last, node.pos.offset + len("typeid"))
	case ^ast.Field:
		if value.type != nil {
			return max(last, last_offset(value.type))
		}
	case ^ast.Tag_Expr:
		if value.expr != nil {
			return max(last, value.expr.end.offset)
		}
	}
	return last
}

first_offset :: proc(node: ^ast.Node) -> int {
	first := node.pos.offset
	leading: ^ast.Node
	#partial switch value in node.derived {
	case ^ast.Value_Decl:
		leading = first_attribute(value.attributes[:])
	case ^ast.Foreign_Block_Decl:
		leading = first_attribute(value.attributes[:])
	case ^ast.Foreign_Import_Decl:
		leading = first_attribute(value.attributes[:])
	case ^ast.Import_Decl:
		leading = first_attribute(value.attributes[:])
	case ^ast.Array_Type:
		leading = value.tag
	case ^ast.Dynamic_Array_Type:
		leading = value.tag
	case ^ast.Fixed_Capacity_Dynamic_Array_Type:
		leading = value.tag
	case ^ast.Pointer_Type:
		leading = value.tag
	case ^ast.Comp_Lit:
		if value.type != nil {
			first = min(first, first_offset(value.type))
		}
		leading = value.tag
	case ^ast.Block_Stmt:
		leading = value.label
	case ^ast.If_Stmt:
		leading = value.label
	case ^ast.For_Stmt:
		leading = value.label
	case ^ast.Range_Stmt:
		leading = value.label
	case ^ast.Switch_Stmt:
		leading = value.label
	case ^ast.Type_Switch_Stmt:
		leading = value.label
	}
	if leading != nil {
		first = min(first, leading.pos.offset)
	}
	return first
}

@(private = "file")
first_attribute :: proc(attributes: []^ast.Attribute) -> ^ast.Node {
	first: ^ast.Node
	for attribute in attributes {
		if first == nil || attribute.pos.offset < first.pos.offset {
			first = attribute
		}
	}
	return first
}
