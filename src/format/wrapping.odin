package format

import "core:slice"
import "core:strings"

MAX_WRAPPING_PASSES :: 12

@(private)
lay_out_within_width :: proc(state: ^State) {
	if state.style.line_width == 0 {
		lay_out(state)
		line_up(state)
		hang_lines(state)
		return
	}
	scanned := state.tokens
	for _ in 0 ..< MAX_WRAPPING_PASSES {
		state.tokens = slice.clone(scanned)
		state.previous = {}
		state.before_previous = {}
		state.previous_index = 0
		lay_out(state)
		line_up(state)
		hang_lines(state)
		if !break_long_lines(state, scanned) {
			return
		}
	}
}

@(private = "file")
break_long_lines :: proc(state: ^State, scanned: []Token) -> (has_broken: bool) {
	for line, i in state.lines {
		end := int(state.lines[i + 1].first_token) if i + 1 < len(state.lines) else len(state.tokens) - 1
		start := int(line.first_token)
		if start < end && is_too_long(state, line, state.tokens[start:end]) && break_widest_list(state, scanned, start, end) {
			has_broken = true
		}
	}
	return
}

@(private = "file")
is_too_long :: proc(state: ^State, line: Line, tokens: []Token) -> bool {
	first := tokens[0]
	if first.is_locked || first.keeps_words || line.is_table_row && (first.kind == .Open_Brace || starts_number(first.kind)) {
		return false
	}
	width := line.indentation.levels * state.style.tab_width + len(line.indentation.rest)
	for token, i in tokens {
		if token.kind == .Do {
			return false
		}
		if token.kind == .Comment && i == len(tokens) - 1 {
			break
		}
		if strings.index_byte(state.code[token.start:token.end], '\n') >= 0 {
			return false
		}
		width += int(token.gap + token.width)
	}
	return width > state.style.line_width
}

@(private = "file")
break_widest_list :: proc(state: ^State, scanned: []Token, start, end: int) -> bool {
	best_opener, best_closer, best_width := 0, 0, 0
	for index := start; index < end; index += 1 {
		if !state.tokens[index].opens_list {
			continue
		}
		closer, has_comma := end_of_list(state.tokens[:end], index)
		if closer < 0 || !has_comma {
			continue
		}
		width := int(state.tokens[closer].end - state.tokens[index].start)
		if width > best_width {
			best_opener, best_closer, best_width = index, closer, width
		}
		index = closer
	}
	if best_width == 0 {
		return false
	}
	names_share_types := declares_fields(scanned[best_opener:best_closer + 1])
	depth := 0
	has_type := false
	for index in best_opener ..= best_closer {
		kind := scanned[index].kind
		if is_closing(kind) {
			depth -= 1
		}
		follows_comma := depth == 1 && scanned[index - 1].kind == .Comma
		shares_the_type := follows_comma && names_share_types && !has_type
		if follows_comma {
			has_type = false
		}
		has_type ||= depth == 1 && kind == .Colon
		starts_list_line := index == best_opener + 1 || follows_comma && !shares_the_type || index == best_closer
		if index > best_opener && starts_list_line {
			scanned[index].starts_line = true
			scanned[index].is_wrapped = true
			scanned[index].line_breaks = 1
		}
		if is_opening(kind) {
			depth += 1
		}
	}
	return true
}

@(private = "file")
declares_fields :: proc(list: []Token) -> bool {
	depth, colons := 0, 0
	for token in list {
		if is_opening(token.kind) {
			depth += 1
		} else if is_closing(token.kind) {
			depth -= 1
		} else if depth == 1 && token.kind == .Question {
			return false
		} else if depth == 1 && token.kind == .Colon {
			colons += 1
		}
	}
	return colons > 0
}

@(private = "file")
end_of_list :: proc(tokens: []Token, opener: int) -> (closer: int, has_comma: bool) {
	depth := 0
	for token, i in tokens[opener:] {
		if is_opening(token.kind) {
			depth += 1
		} else if is_closing(token.kind) {
			depth -= 1
			if depth == 0 {
				return opener + i, has_comma
			}
		} else if token.kind == .Comma && depth == 1 {
			has_comma = true
		}
	}
	return -1, false
}

@(private)
old_indentation_of :: proc(state: ^State, index: int) -> string {
	token := state.tokens[index]
	if !token.is_wrapped {
		return indentation_in(state.code, token)
	}
	scope := state.scopes[len(state.scopes) - 1]
	base := state.lines[scope.base_line].old_indentation
	return base if is_closing(token.kind) else strings.concatenate({base, "\t"})
}
