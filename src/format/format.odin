package format

import "core:strings"

Edit :: struct {
	start, end: int,
	new_text:   string,
}

@(private)
State :: struct {
	code:            string,
	tokens:          []Token,
	lines:           [dynamic]Line,
	scopes:          [dynamic]Scope,
	previous:        Token,
	before_previous: Token,
	current:         int,
	space_unit:      int,
}

edits_of :: proc(code: string, allocator := context.allocator) -> []Edit {
	context.allocator = allocator
	state := State {
		code   = code,
		tokens = scan(code),
	}
	if len(state.tokens) == 1 {
		return nil
	}
	lay_out(&state)
	return list_edits(&state)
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
	line := 0
	previous_end := 0
	for token, index in state.tokens {
		if token.line_breaks > 0 || index == 0 {
			line += 1
		}
		old_gap := state.code[previous_end:token.start]
		if !token.is_gap_verbatim {
			new_gap := gap_before(token, old_gap, state.lines[line - 1].indentation, index == 0)
			replace_gap(&edits, previous_end, old_gap, new_gap)
		}
		previous_end = int(token.end)
	}
	return edits[:]
}

@(private = "file")
gap_before :: proc(token: Token, old_gap: string, indentation: Indentation, is_first: bool) -> string {
	if token.line_breaks == 0 && !is_first && token.kind != .EOF {
		switch token.space {
		case .None:
			return ""
		case .One:
			return " "
		case .As_Written:
			return old_gap
		}
	}
	line_break := "\r\n" if strings.contains(old_gap, "\r\n") else "\n"
	if token.kind == .EOF {
		return line_break
	}
	line_breaks := strings.repeat(line_break, int(token.line_breaks))
	return strings.concatenate({line_breaks, strings.repeat("\t", indentation.levels), indentation.rest})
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
