package syntax

import "core:odin/ast"
import "parser"

Body_Memory :: parser.Body_Memory

Body_Finder :: struct {
	data: rawptr,
	find: proc(data: rawptr, file: ^File, literal: ^ast.Proc_Lit) -> ^ast.Stmt,
}

skip_bodies :: proc(file: ^File) {
	assert(!is_parsed(file), "the bodies can only be left out before the file is parsed")
	file.skips_bodies = true
}

is_body_skipped :: proc(file: ^File, literal: ^ast.Proc_Lit) -> bool {
	if !file.skips_bodies || literal.body == nil {
		return false
	}
	body, is_block := literal.body.derived.(^ast.Block_Stmt)
	return is_block && len(body.stmts) == 0 && body.open.offset + 1 < body.close.offset
}

parse_body :: proc(file: ^File, literal: ^ast.Proc_Lit, memory: ^Body_Memory, allocator := context.allocator) -> ^ast.Stmt {
	if !is_body_skipped(file, literal) {
		return literal.body
	}
	context.allocator = allocator
	return parser.parse_skipped_body(&file.parsed_tree, literal.body.derived.(^ast.Block_Stmt), memory)
}

walk_with_bodies :: proc(visitor: ^ast.Visitor, file: ^File, node: ^ast.Node, bodies: Body_Finder) {
	Walk :: struct {
		outer:  ^ast.Visitor,
		file:   ^File,
		bodies: Body_Finder,
	}

	visit :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
		walk := (^Walk)(visitor.data)
		if walk.outer->visit(node) == nil || node == nil {
			return nil
		}
		literal, is_procedure := node.derived.(^ast.Proc_Lit)
		if !is_procedure || !is_body_skipped(walk.file, literal) {
			return visitor
		}
		ast.walk(visitor, literal.type)
		ast.walk(visitor, walk.bodies.find(walk.bodies.data, walk.file, literal))
		for clause in literal.where_clauses {
			ast.walk(visitor, clause)
		}
		walk.outer->visit(nil)
		return nil
	}

	walk := Walk{visitor, file, bodies}
	inner := ast.Visitor{visit, &walk}
	ast.walk(&inner, node)
}

@(private = "file")
NODE_BYTES_PER_SOURCE_BYTE :: 64

PARSE_AGAIN := Body_Finder{find = parse_body_once}

@(private = "file")
parse_body_once :: proc(data: rawptr, file: ^File, literal: ^ast.Proc_Lit) -> ^ast.Stmt {
	memory: Body_Memory
	if is_body_skipped(file, literal) {
		length := literal.body.end.offset - literal.body.pos.offset
		memory.nodes = make([]byte, clamp(length * NODE_BYTES_PER_SOURCE_BYTE, 1 << 10, parser.NODE_CHUNK_SIZE))
	}
	return parse_body(file, literal, &memory)
}
