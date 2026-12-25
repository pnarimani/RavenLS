package format

import "../syntax/parser"
import "core:odin/tokenizer"
import "core:strings"

@(private)
Token :: struct {
	kind:             tokenizer.Token_Kind,
	start, end:       i32,
	line_breaks:      i32,
	starts_line:      bool,
	ends_statement:   bool,
	is_removed:       bool,
	gets_comma:       bool,
	is_gap_verbatim:  bool,
	is_anchor:        bool,
	is_wrapped:       bool,
	opens_list:       bool,
	is_locked:        bool,
	keeps_words:      bool,
	starts_chunk:     bool,
	needs_blank_line: bool,
	role:             Role,
	space:            Space,
	old_gap:          i32,
	gap:              i32,
	old_column:       i32,
	width:            i32,
	column:           i32,
}

@(private)
scan :: proc(code: string, allocator := context.allocator) -> []Token {
	tokens := make([dynamic]Token, 0, len(code) / 4 + 16, allocator)
	state: parser.Tokenizer
	parser.init_tokenizer(&state, code, "", nil)
	state.flags = {.Insert_Semicolon}
	end := length_of_byte_order_mark(code)
	last := -1
	for {
		scanned := parser.scan(&state)
		if scanned.kind == .Semicolon && scanned.text == "\n" {
			tokens[last].ends_statement = true
			continue
		}
		start := scanned.pos.offset
		text := strings.trim_suffix(scanned.text, "\r")
		if scanned.kind == .File_Tag && strings.has_prefix(code[start + len(scanned.text):], "/") {
			text = strings.trim_right(text, " \t")
		}
		token := Token{kind = scanned.kind, start = i32(start), end = i32(start + len(text))}
		if scanned.kind == .EOF {
			token.start = i32(len(code))
			token.end = token.start
		}
		token.line_breaks, token.is_gap_verbatim = read_gap(code[end:token.start])
		token.starts_line = token.line_breaks > 0 || len(tokens) == 0
		append(&tokens, token)
		if scanned.kind == .EOF {
			return tokens[:]
		}
		if scanned.kind != .Comment {
			last = len(tokens) - 1
		}
		end = int(token.end)
	}
}

@(private)
length_of_byte_order_mark :: proc(code: string) -> int {
	BYTE_ORDER_MARK :: "\ufeff"
	return len(BYTE_ORDER_MARK) if strings.has_prefix(code, BYTE_ORDER_MARK) else 0
}

@(private = "file")
read_gap :: proc(gap: string) -> (line_breaks: i32, is_verbatim: bool) {
	for character in transmute([]byte)gap {
		switch character {
		case '\n':
			line_breaks += 1
		case ' ', '\t', '\r':
		case:
			is_verbatim = true
		}
	}
	return
}
