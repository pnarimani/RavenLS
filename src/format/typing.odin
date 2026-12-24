package format

import "core:odin/tokenizer"
import "core:strings"

edits_after_typing :: proc(code: string, typed: byte, offset: int, style := DEFAULT_STYLE, known := Known{}, allocator := context.allocator) -> []Edit {
	context.allocator = allocator
	careful := spaces_only(style)
	careful.keeps_last_line = true
	tokens := scan(code)
	start := offset
	switch typed {
	case '\n':
		return edits_after_line_break(code, tokens, offset, careful, known)
	case ';':
		if !ends_token_at(tokens, offset, .Semicolon) {
			return nil
		}
	case '}':
		opener, found := opener_before(tokens, offset)
		if !found {
			return nil
		}
		start = opener
	case:
		return nil
	}
	lines := whole_lines(code, {start, offset})
	edits, _ := edits_in_window(window_around(code, tokens, lines, careful, known), lines)
	return edits
}

@(private = "file")
edits_after_line_break :: proc(code: string, tokens: []Token, offset: int, style: Style, known: Known) -> []Edit {
	line_start := strings.last_index_byte(code[:offset], '\n') + 1
	if line_start == 0 {
		return nil
	}
	line_length := strings.index_byte(code[line_start:], '\n')
	line_end := line_start + line_length if line_length >= 0 else len(code)
	above_start := strings.last_index_byte(code[:line_start - 1], '\n') + 1
	above := code[above_start:line_start - 1]
	line := code[line_start:line_end]
	window := window_around(code, tokens, {above_start, line_end}, style, known)
	if !is_blank_line(line) {
		edits, _ := edits_in_window(window, whole_lines(code, {above_start, line_end}))
		return edits
	}

	edits := make([dynamic]Edit)
	below, below_start := window, line_start
	if !is_blank_line(above) {
		edits_above, _ := edits_in_window(window, {above_start, line_start})
		if is_block_still_typed(code[line_end:]) {
			edits_above = without_lost_padding(code, edits_above)
		}
		append(&edits, ..edits_above)
		for edit in edits_above {
			if edit.end <= line_start {
				below_start += len(edit.new_text) - (edit.end - edit.start)
			}
		}
		corrected := apply(code, edits_above)
		below = window_around(corrected, scan(corrected), {above_start, below_start + len(line)}, style, known)
	} else if kept_end := len(strings.trim_right(above, "\r")); kept_end > 0 {
		append(&edits, Edit{above_start, above_start + kept_end, ""})
	}
	indentation, is_known := indentation_for_new_line(below, below_start - below.start)
	if !is_known {
		return nil
	}
	replace_gap(&edits, line_start, strings.trim_right(line, "\r"), indentation)
	return edits[:]
}

@(private = "file")
is_blank_line :: proc(line: string) -> bool {
	return strings.trim_left(line, " \t\r") == ""
}

@(private = "file")
is_block_still_typed :: proc(rest: string) -> bool {
	next := strings.trim_left(rest, " \t\r\n")
	return next == "" || next[0] == '}' || next[0] == ')' || next[0] == ']'
}

@(private = "file")
without_lost_padding :: proc(code: string, edits: []Edit) -> []Edit {
	kept := 0
	for edit in edits {
		if !is_lost_padding(code, edit) {
			edits[kept] = edit
			kept += 1
		}
	}
	return edits[:kept]
}

@(private = "file")
is_lost_padding :: proc(code: string, edit: Edit) -> bool {
	removed := code[edit.start:edit.end]
	if edit.new_text != "" || removed == "" || strings.trim_left(removed, " ") != "" || edit.start < 2 || code[edit.start - 1] != ' ' {
		return false
	}
	next := code[edit.end:]
	return code[edit.start - 2] == ':' || strings.has_prefix(next, "=") || strings.has_prefix(next, ":") || strings.has_prefix(next, "//") || strings.has_prefix(next, "/*")
}

@(private = "file")
STAND_IN :: "_"

@(private = "file")
indentation_for_new_line :: proc(window: Window, line_start: int) -> (indentation: string, ok: bool) {
	filled := strings.concatenate({window.code[:line_start], STAND_IN, window.code[line_start:]})
	state := State {
		code       = filled,
		style      = window.style,
		tokens     = scan(filled),
		space_unit = window.known.space_unit.? or_else 0,
	}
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
ends_token_at :: proc(tokens: []Token, offset: int, kind: tokenizer.Token_Kind) -> bool {
	for token in tokens {
		if int(token.end) >= offset {
			return int(token.end) == offset && token.kind == kind
		}
	}
	return false
}

@(private = "file")
opener_before :: proc(tokens: []Token, offset: int) -> (opener: int, found: bool) {
	openers := make([dynamic]int, 0, 16)
	for token in tokens {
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
