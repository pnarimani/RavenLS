package completion

import "../../sema"
import "../../syntax/parser"

@(private = "file")
LOOPED_BONUS :: 200

@(private = "file")
MAX_COUNT :: 1024

@(private)
Unroll :: enum u8 {
	None,
	Full,
	Grouped,
}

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
unroll_after_in :: proc(code: ^Code) -> Unroll {
	i := len(code.lexemes) - 1
	if kind_at(code, i) != .In {
		return .None
	}
	i -= 1
	for kind_at(code, i) == .Ident && !is_directive(code, i) || kind_at(code, i) == .Comma || kind_at(code, i) == .And {
		i -= 1
	}
	if kind_at(code, i) != .For || !ends_unroll(code, i - 1) {
		return .None
	}
	return .Grouped if kind_at(code, i - 1) == .Close_Paren else .Full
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

@(private)
offer_unroll_tail :: proc(c: ^Completer) {
	for i in innermost(c).opening + 1 ..< len(c.lexemes) {
		if text_of(c, c.lexemes[i]) == "tail" {
			return
		}
	}
	offer(c, {label = "tail", insert = named_value(c, "tail"), kind = .Field})
}

@(private)
offer_unroll_values :: proc(c: ^Completer) {
	if text_of(c, c.lexemes[len(c.lexemes) - 2]) != "tail" {
		return
	}
	c.expected = sema.unroll_tail_type(c.session)
	if c.expected == nil {
		return
	}
	offer_expected_values(c, c.start)
	find_visible_names(c)
	for visible in c.visible {
		symbol := visible.symbol
		if _, is_match := score_of(c, symbol.name); !is_match || symbol.kind != .Constant {
			continue
		}
		if sema.type_of(c.session, symbol) != nil && sema.agreement_of(c.session, symbol, c.expected) == .Same {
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

@(private)
fits_unroll :: proc(c: ^Completer, unroll: Unroll, visible: sema.Visible_Name) -> (bonus: i32, fits: bool) {
	symbol := visible.symbol
	if unroll == .None {
		return 0, true
	}
	#partial switch symbol.kind {
	case .Type:
		base := sema.base_type(symbol.type)
		if base == nil || visible.origin == .Universe {
			return 0, true
		}
		_, is_enum := base.variant.(sema.Enum)
		return LOOPED_BONUS if is_enum else 0, true
	case .Variable, .Parameter, .Constant:
	case:
		return 0, true
	}
	base := sema.base_type(symbol.type)
	if base == nil {
		return 0, true
	}
	is_grouped := unroll == .Grouped
	#partial switch variant in base.variant {
	case sema.Array:
		return LOOPED_BONUS, !variant.is_simd
	case sema.Enumerated_Array:
		return LOOPED_BONUS, true
	case sema.Slice, sema.Dynamic_Array, sema.Fixed_Dynamic_Array:
		return LOOPED_BONUS, is_grouped
	case sema.Soa:
		return LOOPED_BONUS, is_grouped || variant.kind == .Fixed
	case sema.Map, sema.Bit_Set:
		return 0, false
	case sema.Basic:
		if .String in variant.families {
			return LOOPED_BONUS, !is_grouped && symbol.kind == .Constant && variant.kind != .Cstring && variant.kind != .Cstring16
		}
	}
	return 0, true
}
