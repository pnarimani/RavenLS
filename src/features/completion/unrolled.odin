package completion

import "../../sema"
import "../../syntax/parser"

@(private = "file")
MAX_COUNT :: 1024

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

@(private)
offer_unroll_counts :: proc(c: ^Completer) {
	if is_before_a_loop_of_three_parts(c) {
		offer(c, {label = "1", kind = .Constant})
		return
	}
	find_visible_names(c)
	for visible in c.visible {
		symbol := visible.symbol
		if _, is_match := score_of(c, symbol.name); !is_match {
			continue
		}
		if symbol.kind == .Import || symbol.kind == .Constant && is_count(c, symbol) {
			offer(c, {label = symbol.name, kind = kind_of(symbol), symbol = symbol})
		}
	}
}

@(private = "file")
is_count :: proc(c: ^Completer, symbol: ^sema.Symbol) -> bool {
	base := sema.base_type(sema.type_of(c.session, symbol))
	if base == nil {
		return false
	}
	basic, is_basic := base.variant.(sema.Basic)
	if !is_basic || .Integer not_in basic.families && .Rune not_in basic.families {
		return false
	}
	value, is_known := symbol.value.(i128)
	return is_known && value >= 1 && value <= MAX_COUNT
}

@(private = "file")
is_before_a_loop_of_three_parts :: proc(c: ^Completer) -> bool {
	rest := c.text[c.end:]
	scanner := parser.Tokenizer {
		flags = {.Insert_Semicolon},
	}
	parser.init_tokenizer(&scanner, rest, c.ctx.file.path, nil)
	token := parser.scan(&scanner)
	if token.kind != .Close_Paren {
		return false
	}
	if parser.scan(&scanner).kind != .For {
		return false
	}
	depth := 0
	for {
		token = parser.scan(&scanner)
		#partial switch token.kind {
		case .Open_Paren, .Open_Bracket:
			depth += 1
		case .Close_Paren, .Close_Bracket:
			depth -= 1
		case .Open_Brace:
			if depth <= 0 {
				return true
			}
		case .Semicolon:
			return token.text == ";"
		case .In:
			if depth <= 0 {
				return false
			}
		case .EOF:
			return false
		}
	}
}
