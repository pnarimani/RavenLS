package format

import "core:odin/tokenizer"
import "core:strings"

edits_after_typing :: proc(code: string, typed: byte, offset: int, style := DEFAULT_STYLE, known := Known{}, allocator := context.allocator) -> []Edit {
	context.allocator = allocator
	careful := style
	careful.line_width = 0
	careful.keeps_braces = true
	careful.keeps_semicolons = true
	careful.keeps_last_commas = true
	switch typed {
	case '\n':
		return edits_after_line_break(code, offset, careful, known)
	case ';':
		if ends_token_at(code, offset, .Semicolon) {
			return edits_in(code, {offset - 1, offset}, careful, known)
		}
	case '}':
		if opener, found := opener_before(code, offset); found {
			return edits_in(code, {opener, offset}, careful, known)
		}
	}
	return nil
}

@(private = "file")
edits_after_line_break :: proc(code: string, offset: int, style: Style, known: Known) -> []Edit {
	line_start := strings.last_index_byte(code[:offset], '\n') + 1
	if line_start == 0 {
		return nil
	}
	line_length := strings.index_byte(code[line_start:], '\n')
	line_end := line_start + line_length if line_length >= 0 else len(code)
	above_start := strings.last_index_byte(code[:line_start - 1], '\n') + 1
	above := code[above_start:line_start - 1]
	line := code[line_start:line_end]
	if strings.trim_space(line) != "" {
		return edits_in(code, {above_start, line_end}, style, known)
	}

	edits := make([dynamic]Edit)
	indentation, is_known := indentation_for_new_line(code, line_start, style)
	if !is_known {
		return nil
	}
	if strings.trim_space(above) != "" {
		append(&edits, ..edits_in(code, {above_start, line_start}, style, known))
	} else if kept_end := len(strings.trim_right(above, "\r")); kept_end > 0 {
		append(&edits, Edit{above_start, above_start + kept_end, ""})
	}
	replace_gap(&edits, line_start, strings.trim_right(line, "\r"), indentation)
	return edits[:]
}

@(private = "file")
STAND_IN :: "_"

@(private = "file")
indentation_for_new_line :: proc(code: string, line_start: int, style: Style) -> (indentation: string, ok: bool) {
	filled := strings.concatenate({code[:line_start], STAND_IN, code[line_start:]})
	state := State {
		code   = filled,
		style  = style,
		tokens = scan(filled),
	}
	state.space_unit = find_space_unit(filled, state.tokens)
	follow_file_indentation(&state)
	for &token in state.tokens {
		token.is_locked = int(token.start) != line_start
	}
	lay_out(&state)
	for line in state.lines {
		if int(state.tokens[line.first_token].start) == line_start {
			write_indentation(&state, line.indentation)
			return strings.to_string(state.gap), true
		}
	}
	return
}

@(private = "file")
ends_token_at :: proc(code: string, offset: int, kind: tokenizer.Token_Kind) -> bool {
	for token in scan(code) {
		if int(token.end) >= offset {
			return int(token.end) == offset && token.kind == kind
		}
	}
	return false
}

@(private = "file")
opener_before :: proc(code: string, offset: int) -> (opener: int, found: bool) {
	openers := make([dynamic]int, 0, 16)
	for token in scan(code) {
		if int(token.start) >= offset {
			return
		}
		#partial switch token.kind {
		case .Open_Brace:
			append(&openers, int(token.start))
		case .Close_Brace:
			last, any_open := pop_safe(&openers)
			if int(token.end) == offset {
				return last, any_open
			}
		}
	}
	return
}
