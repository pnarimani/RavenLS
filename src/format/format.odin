package format

import "core:strings"

Edit :: struct {
	start, end: int,
	new_text:   string,
}

@(private)
State :: struct {
	code:            string,
	style:           Style,
	tokens:          []Token,
	lines:           [dynamic]Line,
	columns:         [dynamic]Column,
	scopes:          [dynamic]Scope,
	previous:        Token,
	before_previous: Token,
	previous_index:  int,
	current:         int,
	space_unit:      int,
}

edits_of :: proc(code: string, style := DEFAULT_STYLE, allocator := context.allocator) -> (edits: []Edit, ok: bool) #optional_ok {
	context.allocator = allocator
	return keep_if_safe(code, unchecked_edits_of(code, style))
}

unchecked_edits_of :: proc(code: string, style := DEFAULT_STYLE) -> []Edit {
	state := State {
		code   = code,
		style  = style,
		tokens = scan(code),
	}
	if len(state.tokens) == 1 {
		return nil
	}
	lay_out(&state)
	line_up(&state)
	return list_edits(&state)
}

@(private = "file")
lay_out :: proc(state: ^State) {
	state.space_unit = find_space_unit(state.code, state.tokens)
	state.lines = make([dynamic]Line, 0, len(state.tokens) / 6 + 16)
	state.scopes = make([dynamic]Scope, 0, 32)
	append(&state.scopes, Scope{kind = .File, is_at_start = true})
	for &token, index in state.tokens {
		change_optional_tokens(state, index)
		if token.starts_line {
			begin_line(state, index, indentation_in(state.code, token))
			if token.kind != .Comment {
				end_element_at_line_break(state, index)
			}
		}
		state.current = index
		if token.kind != .Comment && token.kind != .EOF {
			state.tokens[index].role = role_of(state, index)
		}
		note_anchor(state, index)
		if !token.starts_line && token.kind != .EOF {
			state.tokens[index].space = space_before(state, index)
			state.tokens[index].is_gap_verbatim ||= state.scopes[len(state.scopes) - 1].is_assembly
		}
		if token.kind == .Comment || token.kind == .EOF {
			continue
		}
		follow_token(state, index)
		state.before_previous = state.previous
		state.previous = state.tokens[index]
		state.previous_index = index
	}
}

@(private = "file")
list_edits :: proc(state: ^State) -> []Edit {
	edits := make([dynamic]Edit)
	line := -1
	previous_end := 0
	for token, index in state.tokens {
		old_gap := state.code[previous_end:token.start]
		start := previous_end
		previous_end = int(token.end)
		if token.starts_line {
			line += 1
		}
		if token.is_removed {
			append_edit(&edits, start, int(token.end), "")
			continue
		}
		is_kept := !token.starts_line && token.kind != .EOF && len(old_gap) == int(token.gap) && is_blank(old_gap)
		if !is_kept && !token.is_gap_verbatim {
			replace_gap(&edits, start, old_gap, gap_before(state, index, old_gap, state.lines[line].indentation))
		}
		if token.gets_comma {
			append_edit(&edits, int(token.end), int(token.end), ",")
		}
	}
	return edits[:]
}

@(private = "file")
append_edit :: proc(edits: ^[dynamic]Edit, start, end: int, new_text: string) {
	if len(edits) > 0 {
		last := &edits[len(edits) - 1]
		if last.end == start {
			last.end = end
			last.new_text = strings.concatenate({last.new_text, new_text})
			return
		}
	}
	append(edits, Edit{start, end, new_text})
}

@(private = "file")
is_blank :: proc(gap: string) -> bool {
	for character in transmute([]byte)gap {
		if character != ' ' {
			return false
		}
	}
	return true
}

@(private = "file")
gap_before :: proc(state: ^State, index: int, old_gap: string, indentation: Indentation) -> string {
	token := state.tokens[index]
	spaces := strings.repeat(" ", int(token.gap))
	if token.kind != .EOF && !token.starts_line {
		return spaces
	}
	line_break := "\r\n" if strings.contains(old_gap, "\r\n") else "\n"
	if token.kind == .EOF {
		return line_break
	}
	line_breaks := strings.repeat(line_break, line_breaks_before(state, index))
	unit := strings.repeat(" ", state.style.tab_width) if state.style.indents_with_spaces else "\t"
	return strings.concatenate({line_breaks, strings.repeat(unit, indentation.levels), indentation.rest, spaces})
}

@(private = "file")
line_breaks_before :: proc(state: ^State, index: int) -> int {
	token := state.tokens[index]
	if index == 0 {
		return 0
	}
	before := state.tokens[index - 1]
	if before.kind == .Comment && !before.starts_line {
		before = state.tokens[index - 2]
	}
	limit := state.style.max_blank_lines + 1
	if is_opening(before.kind) || is_closing(token.kind) {
		limit = 1
	} else if token.kind == .Open_Brace || token.kind == .Else || token.kind == .Where {
		limit = max(limit, 2)
	}
	return min(limit, int(token.line_breaks))
}

@(private = "file")
replace_gap :: proc(edits: ^[dynamic]Edit, start: int, old_gap, new_gap: string) {
	if old_gap == new_gap {
		return
	}
	kept_start := strings.prefix_length(old_gap, new_gap)
	kept_end := 0
	for kept_end < min(len(old_gap), len(new_gap)) - kept_start && old_gap[len(old_gap) - 1 - kept_end] == new_gap[len(new_gap) - 1 - kept_end] {
		kept_end += 1
	}
	append_edit(edits, start + kept_start, start + len(old_gap) - kept_end, new_gap[kept_start:len(new_gap) - kept_end])
}
