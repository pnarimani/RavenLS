package syntax

import "core:odin/ast"
import "core:strconv"
import "core:strings"

Quoted :: struct {
	value:      string,
	start, end: int,
}

quoted_text :: proc(literal: string, offset: int, allocator := context.allocator) -> (quoted: Quoted, ok: bool) {
	if len(literal) < 2 || literal[0] != literal[len(literal) - 1] {
		return
	}
	inside := literal[1:len(literal) - 1]
	quoted = {inside, offset + 1, offset + 1 + len(inside)}
	if literal[0] == '`' || !strings.contains_rune(inside, '\\') {
		return quoted, true
	}
	error: strconv.Error
	quoted.value, _, error = strconv.unquote_string(literal, allocator)
	return quoted, error == nil
}

quoted_expression :: proc(expression: ^ast.Expr, allocator := context.allocator) -> (quoted: Quoted, ok: bool) {
	if expression == nil {
		return
	}
	literal := expression.derived.(^ast.Basic_Lit) or_return
	if literal.tok.kind != .String {
		return
	}
	return quoted_text(literal.tok.text, literal.pos.offset, allocator)
}
