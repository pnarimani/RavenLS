package variables

import "../../refactor"
import "core:fmt"
import "core:odin/ast"

@(private)
runs_later_reason :: proc(callee: string) -> string {
	return fmt.aprintf("'%s' runs something at the end of the block around it, so the call stays where it is", callee)
}

@(private)
unknown_name :: proc(found: ^refactor.Scan, node: ^ast.Node) -> (name: string, is_unknown: bool) {
	for &used in refactor.names_within(found, node.pos.offset, node.end.offset) {
		if used.written == nil && !refactor.is_member(&used) {
			return found.file.text[used.start:used.end], true
		}
	}
	return
}

@(private)
placed_reason :: proc(directive: string) -> string {
	return fmt.aprintf("'%s' would mean another place after the change", directive)
}
