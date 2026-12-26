package completion

@(private)
is_unroll_call :: proc(code: ^Code, opening: int) -> bool {
	return is_directive(code, opening - 1) && text_of(code, code.lexemes[opening - 1]) == "unroll"
}

@(private)
ends_unroll :: proc(code: ^Code, last: int) -> bool {
	if last < 0 {
		return false
	}
	lexeme := code.lexemes[last]
	if lexeme.kind == .Close_Paren {
		return lexeme.bracket == .Directive_Call && is_unroll_call(code, lexeme.partner)
	}
	return is_directive(code, last) && text_of(code, lexeme) == "unroll"
}

@(private)
is_unrolled_once :: proc(code: ^Code) -> bool {
	last := len(code.lexemes) - 1
	return kind_at(code, last) == .Close_Paren && code.lexemes[last].partner == last - 2 && text_of(code, code.lexemes[last - 1]) == "1"
}
