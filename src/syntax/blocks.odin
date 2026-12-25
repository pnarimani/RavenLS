package syntax

import "core:odin/ast"

are_blocks_closed :: proc(file: ^File, around: []^ast.Node) -> bool {
	for node in around {
		block, is_block := node.derived.(^ast.Block_Stmt)
		if is_block && !block.uses_do && !is_closing_brace(file, block.close.offset) {
			return false
		}
	}
	return true
}

is_closing_brace :: proc(file: ^File, offset: int) -> bool {
	return offset < len(file.text) && file.text[offset] == '}'
}
