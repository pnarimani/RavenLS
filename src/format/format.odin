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
	current:         int,
	space_unit:      int,
}

edits_of :: proc(code: string, style := DEFAULT_STYLE, allocator := context.allocator) -> []Edit {
	context.allocator = allocator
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
	return keep_if_safe(code, list_edits(&state))
}

@(private = "file")
lay_out :: proc(state: ^State) {
	state.space_unit = find_space_unit(state.code, state.tokens)
	state.lines = make([dynamic]Line, 0, len(state.tokens) / 6 + 16)
	state.scopes = make([dynamic]Scope, 0, 32)
	append(&state.scopes, Scope{kind = .File, is_at_start = true})
	for token, index in state.tokens {
		if index == 0 || token.line_breaks > 0 {
			begin_line(state, index, indentation_in(state.code, token))
			if token.kind != .Comment {
				end_element_at_line_break(state, index)
			}
		}
		state.current = index
		if token.kind != .Comment && token.kind != .EOF {
			state.tokens[index].role = role_of(state, index)
		}
		if index > 0 && token.line_breaks == 0 && token.kind != .EOF {
			state.tokens[index].space = space_before(state, index)
			state.tokens[index].is_gap_verbatim ||= state.scopes[len(state.scopes) - 1].is_assembly
		}
		if token.kind == .Comment || token.kind == .EOF {
			continue
		}
		follow_token(state, index)
		state.before_previous = state.previous
		state.previous = state.tokens[index]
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
		if token.line_breaks > 0 || index == 0 {
			line += 1
		} else if token.kind != .EOF && !token.is_gap_verbatim && len(old_gap) == int(token.gap) && is_blank(old_gap) {
			continue
		}
		if !token.is_gap_verbatim {
			replace_gap(&edits, start, old_gap, gap_before(state, index, old_gap, state.lines[line].indentation))
		}
	}
	return edits[:]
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
	if token.kind != .EOF && token.line_breaks == 0 && index > 0 {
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
	if before.kind == .Comment && before.line_breaks == 0 && index > 1 {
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
	append(edits, Edit{start + kept_start, start + len(old_gap) - kept_end, new_gap[kept_start:len(new_gap) - kept_end]})
}
