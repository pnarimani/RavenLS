package parameters

import "../../syntax"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strings"

@(private)
field_span :: proc(code: string, field: ^ast.Field) -> Span {
	start, end := syntax.extent_of(field)
	for {
		before := strings.trim_right(code[:start], " \t")
		word := len(before)
		for word > 0 && (is_word(before[word - 1])) {
			word -= 1
		}
		is_keyword := before[word:] == "using"
		is_directive := word > 0 && word < len(before) && before[word - 1] == '#'
		if !is_keyword && !is_directive {
			return {start, end}
		}
		start = word - 1 if is_directive else word
	}
}

@(private = "file")
is_word :: proc(character: byte) -> bool {
	switch character {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_':
		return true
	}
	return false
}

@(private)
signature_list :: proc(code: string, literal: ^ast.Proc_Lit) -> List {
	list := literal.type.params
	spans := make([]Span, len(list.list))
	for field, i in list.list {
		spans[i] = field_span(code, field)
	}
	return {code, opening_parenthesis(code, literal.type.pos.offset), list.end.offset, spans}
}

@(private)
opening_parenthesis :: proc(code: string, from: int) -> int {
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, code[from:], "", proc(position: tokenizer.Pos, message: string, arguments: ..any) {})
	for {
		#partial switch token := tokenizer.scan(&scanner); token.kind {
		case .Open_Paren:
			return from + token.pos.offset
		case .EOF:
			return from
		}
	}
}
