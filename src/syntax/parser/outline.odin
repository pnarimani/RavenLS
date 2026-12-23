package parser

@(private = "file")
Block_End :: struct {
	offset:      int,
	line_count:  int,
	line_offset: int,
}

@(private)
skip_to_closing_brace :: proc(p: ^Parser) -> bool {
	if !p.is_outline || p.curr_tok.kind != .Open_Brace {
		return false
	}
	end := find_block_end(p.tok.src, p.tok.offset) or_return
	if end.line_count > 0 {
		p.tok.line_count += end.line_count
		p.tok.line_offset = end.line_offset
	}
	p.tok.offset = end.offset
	p.tok.read_offset = end.offset + 1
	p.tok.ch = '}'
	p.tok.insert_semicolon = false
	advance_token(p)
	return true
}

@(private = "file")
find_block_end :: proc(code: string, start: int) -> (end: Block_End, ok: bool) #no_bounds_check {
	depth := 1
	offset := start
	for offset < len(code) {
		switch code[offset] {
		case '{':
			depth += 1
		case '}':
			depth -= 1
			if depth == 0 {
				end.offset = offset
				return end, true
			}
		case '\n':
			end.line_count += 1
			end.line_offset = offset + 1
		case '"', '\'':
			offset = end_of_quoted(code, offset) or_return
		case '`':
			offset = end_of_raw_string(code, offset, &end) or_return
		case '/':
			if offset + 1 < len(code) && code[offset + 1] == '/' {
				for offset + 1 < len(code) && code[offset + 1] != '\n' {
					offset += 1
				}
			} else if offset + 1 < len(code) && code[offset + 1] == '*' {
				offset = end_of_comment(code, offset, &end) or_return
			}
		}
		offset += 1
	}
	return
}

@(private = "file")
end_of_quoted :: proc(code: string, start: int) -> (last: int, ok: bool) #no_bounds_check {
	quote := code[start]
	if is_tripled(code, start) {
		return
	}
	for offset := start + 1; offset < len(code); offset += 1 {
		switch code[offset] {
		case quote:
			return offset, true
		case '\n':
			return
		case '\\':
			offset += 1
			if offset < len(code) && code[offset] == '\n' {
				return
			}
		}
	}
	return
}

@(private = "file")
end_of_raw_string :: proc(code: string, start: int, end: ^Block_End) -> (last: int, ok: bool) #no_bounds_check {
	if is_tripled(code, start) {
		return
	}
	for offset in start + 1 ..< len(code) {
		switch code[offset] {
		case '`':
			return offset, true
		case '\n':
			end.line_count += 1
			end.line_offset = offset + 1
		}
	}
	return
}

@(private = "file")
end_of_comment :: proc(code: string, start: int, end: ^Block_End) -> (last: int, ok: bool) #no_bounds_check {
	depth := 1
	for offset := start + 2; offset + 1 < len(code); offset += 1 {
		switch {
		case code[offset] == '\n':
			end.line_count += 1
			end.line_offset = offset + 1
		case code[offset] == '/' && code[offset + 1] == '*':
			depth += 1
			offset += 1
		case code[offset] == '*' && code[offset + 1] == '/':
			depth -= 1
			offset += 1
			if depth == 0 {
				return offset, true
			}
		}
	}
	return
}

@(private = "file")
is_tripled :: proc(code: string, offset: int) -> bool {
	return offset + 2 < len(code) && code[offset + 1] == code[offset] && code[offset + 2] == code[offset]
}
