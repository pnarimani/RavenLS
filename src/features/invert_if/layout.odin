package invert_if

import "../../syntax"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strings"

@(private)
Body :: struct {
	start, end:  int,
	head:        string,
	from, to:    int,
	is_inline:   bool,
	is_do:       bool,
	is_tidy:     bool,
	statements:  []^ast.Stmt,
}

@(private)
body_of :: proc(code: string, after: int, statement: ^ast.Stmt) -> (body: Body, ok: bool) {
	block := statement.derived.(^ast.Block_Stmt) or_return
	body.statements = statements_of(block.stmts)
	if block.uses_do {
		if len(block.stmts) != 1 {
			return
		}
		keyword, is_found := last_keyword_in(code, after, block.pos.offset, .Do)
		if !is_found {
			return
		}
		end := syntax.last_offset(block.stmts[0])
		body.start, body.end = keyword, end
		body.from, body.to = block.pos.offset, end
		body.is_do, body.is_inline, body.is_tidy = true, true, true
		return body, true
	}
	open, close := block.open.offset, block.close.offset
	if open >= close || close >= len(code) || code[open] != '{' || code[close] != '}' {
		return
	}
	body.start, body.end = open, close + 1
	if line_start(code, open) == line_start(code, close) {
		inner := code[open + 1:close]
		body.from = open + 1 + len(inner) - len(strings.trim_left_space(inner))
		body.to = max(body.from, open + 1 + len(strings.trim_right_space(inner)))
		body.is_inline, body.is_tidy = true, true
		return body, true
	}
	head_end := line_end_past_comments(code, open + 1)
	body.head = code[open + 1:head_end]
	body.from = next_line(code, head_end)
	body.to = max(body.from, end_of_line_before(code, close))
	body.is_tidy = is_trivia(body.head) && starts_line(code, close)
	return body, true
}

@(private)
statements_of :: proc(statements: []^ast.Stmt) -> []^ast.Stmt {
	found := make([dynamic]^ast.Stmt, 0, len(statements))
	for statement in statements {
		if _, is_empty := statement.derived.(^ast.Empty_Stmt); !is_empty {
			append(&found, statement)
		}
	}
	return found[:]
}

@(private)
has_content :: proc(statement: ^ast.Stmt) -> bool {
	block, is_block := statement.derived.(^ast.Block_Stmt)
	return !is_block || len(statements_of(block.stmts)) > 0
}

@(private)
line_start :: proc(code: string, offset: int) -> int {
	return strings.last_index_byte(code[:offset], '\n') + 1
}

@(private)
statement_start :: proc(code: string, statement: ^ast.Node) -> int {
	offset := syntax.first_offset(statement)
	line := line_start(code, offset)
	before := code[line:offset]
	directive := strings.index_byte(before, '#')
	return line + directive if directive >= 0 && is_blank(before[:directive]) else offset
}

@(private)
text_of :: proc(code: string, statement: ^ast.Node) -> string {
	return code[statement_start(code, statement):syntax.last_offset(statement)]
}

@(private)
line_end :: proc(code: string, offset: int) -> int {
	found := strings.index_byte(code[offset:], '\n')
	end := len(code) if found < 0 else offset + found
	if end > offset && code[end - 1] == '\r' {
		end -= 1
	}
	return end
}

@(private)
line_end_past_comments :: proc(code: string, offset: int) -> int {
	end := line_end(code, offset)
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, code[offset:], "", nil)
	for {
		token := tokenizer.scan(&scanner)
		at := offset + token.pos.offset
		if token.kind == .EOF || at >= end {
			return end
		}
		if token.kind == .Comment && at + len(token.text) > end {
			end = line_end(code, at + len(token.text))
		}
	}
}

@(private)
end_of_line_before :: proc(code: string, offset: int) -> int {
	end := max(line_start(code, offset) - 1, 0)
	if end > 0 && code[end - 1] == '\r' {
		end -= 1
	}
	return end
}

@(private)
next_line :: proc(code: string, offset: int) -> int {
	found := strings.index_byte(code[offset:], '\n')
	return len(code) if found < 0 else offset + found + 1
}

@(private)
after_blank_lines :: proc(code: string, offset: int) -> int {
	found := offset
	for found < len(code) && is_blank(code[found:line_end(code, found)]) {
		found = next_line(code, found)
	}
	return found
}

@(private)
without_blank_lines_at_the_end :: proc(code: string, from, to: int) -> int {
	end := to
	for end > from && line_start(code, end) > from && is_blank(code[line_start(code, end):end]) {
		end = end_of_line_before(code, end)
	}
	return end
}

@(private)
indentation :: proc(code: string, offset: int) -> string {
	start := line_start(code, offset)
	end := start
	for end < len(code) && (code[end] == ' ' || code[end] == '\t') {
		end += 1
	}
	return code[start:end]
}

@(private)
starts_line :: proc(code: string, offset: int) -> bool {
	return line_start(code, offset) + len(indentation(code, offset)) == offset
}

@(private)
has_braces_on_their_own_lines :: proc(code: string, body: Body) -> bool {
	return !body.is_inline && starts_line(code, body.start)
}

@(private)
newline_of :: proc(code: string) -> string {
	first := strings.index_byte(code, '\n')
	return "\r\n" if first > 0 && code[first - 1] == '\r' else "\n"
}

@(private)
is_blank :: proc(text: string) -> bool {
	return strings.trim_space(text) == ""
}

@(private)
is_trivia :: proc(text: string) -> bool {
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, text, "", nil)
	for {
		token := tokenizer.scan(&scanner)
		#partial switch token.kind {
		case .EOF:
			return true
		case .Comment:
		case .Semicolon:
			if token.text != "\n" {
				return false
			}
		case:
			return false
		}
	}
}

@(private)
comments_in :: proc(text: string) -> string {
	found := make([dynamic]string)
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, text, "", nil)
	for {
		token := tokenizer.scan(&scanner)
		#partial switch token.kind {
		case .EOF:
			return strings.join(found[:], " ")
		case .Comment:
			append(&found, token.text)
		}
	}
}

@(private)
separates_statements :: proc(text: string) -> bool {
	return strings.index_any(text[strings.last_index(text, "*/") + 1:], ";\n") >= 0
}

@(private)
keyword_in :: proc(code: string, from, to: int, keyword: tokenizer.Token_Kind) -> (offset: int, ok: bool) {
	scanner: tokenizer.Tokenizer
	tokenizer.init(&scanner, code[from:to], "", nil)
	for {
		token := tokenizer.scan(&scanner)
		#partial switch token.kind {
		case .EOF:
			return
		case keyword:
			return from + token.pos.offset, true
		}
	}
}

@(private = "file")
last_keyword_in :: proc(code: string, from, to: int, keyword: tokenizer.Token_Kind) -> (offset: int, ok: bool) {
	for at := from; at < to; {
		found := keyword_in(code, at, to, keyword) or_break
		offset, ok, at = found, true, found + 1
	}
	return
}

@(private)
reindented :: proc(code: string, start, end: int, from, to: string) -> string {
	Span :: struct {
		start, end: int,
	}
	raw := make([dynamic]Span, context.temp_allocator)
	if strings.index_byte(code[start:end], '`') >= 0 {
		scanner: tokenizer.Tokenizer
		tokenizer.init(&scanner, code[start:end], "", nil)
		for {
			token := tokenizer.scan(&scanner)
			if token.kind == .EOF {
				break
			}
			if token.kind == .String && strings.has_prefix(token.text, "`") {
				append(&raw, Span{start + token.pos.offset, start + token.pos.offset + len(token.text)})
			}
		}
	}
	b := strings.builder_make(0, end - start + 64)
	span := 0
	for offset := start; offset < end; {
		next := min(next_line(code, offset), end)
		line := code[offset:next]
		for span < len(raw) && raw[span].end <= offset {
			span += 1
		}
		is_raw := span < len(raw) && raw[span].start < offset
		if !is_raw && offset == line_start(code, offset) && !is_blank(line) && strings.has_prefix(line, from) {
			strings.write_string(&b, to)
			strings.write_string(&b, line[len(from):])
		} else {
			strings.write_string(&b, line)
		}
		offset = next
	}
	return strings.to_string(b)
}

@(private)
indent_unit :: proc(code: string, outer: string, body: Body) -> string {
	if !body.is_inline {
		for offset := body.from; offset < body.to; offset = next_line(code, offset) {
			inner := indentation(code, offset)
			if is_blank(code[offset:line_end(code, offset)]) {
				continue
			}
			if len(inner) > len(outer) && strings.has_prefix(inner, outer) {
				return inner[len(outer):]
			}
			break
		}
	}
	for offset := 0; offset < len(code); offset = next_line(code, offset) {
		inner := indentation(code, offset)
		if inner != "" && !is_blank(code[offset:line_end(code, offset)]) {
			return inner
		}
	}
	return "\t"
}
