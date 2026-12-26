package format

import "core:odin/ast"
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
	gap:             strings.Builder,

	has_carriage_returns: bool,
}

Known :: struct {
	tree:          ^ast.File,
	error_offsets: []int,
	space_unit:    Maybe(int),

	is_read_by_indentation: Maybe(bool),
}

edits_of :: proc(code: string, style := DEFAULT_STYLE, known := Known{}, allocator := context.allocator) -> (edits: []Edit, ok: bool) #optional_ok {
	context.allocator = allocator
	if style.sorts_imports && len(known.error_offsets) == 0 {
		return sorted_edits(code, style)
	}
	if len(known.error_offsets) > 0 && (known.is_read_by_indentation.? or_else true) {
		if all_edits, is_sound := edits_despite_errors(code, style); is_sound {
			return all_edits, true
		}
	}
	return safe_edits(code, style, nil, known)
}

edits_in :: proc(code: string, selection: Range, style := DEFAULT_STYLE, known := Known{}, allocator := context.allocator) -> (edits: []Edit, ok: bool) #optional_ok {
	context.allocator = allocator
	lines := whole_lines(code, selection)
	return edits_in_window(window_around(code, scan(code), lines, style, known), lines)
}

MAX_CAREFUL_PASSES :: 4

@(private)
safe_edits :: proc(code: string, style: Style, selection: Maybe(Range), known: Known) -> (edits: []Edit, ok: bool) {
	tokens := scan(code)
	words := significant_words(code, tokens)
	parts: [dynamic]Careful_Part
	for pass in 0 ..< MAX_CAREFUL_PASSES {
		if pass > 0 {
			tokens = scan(code)
		}
		edits = find_edits(code, tokens, style, selection, known, parts[:])
		if _, is_safe := keep_if_words_stay(code, edits, words, known.tree); is_safe {
			return edits, true
		}
		if !take_more_care(&parts, refused_parts(code, edits, words)) {
			break
		}
	}
	return nil, false
}

@(private = "file")
take_more_care :: proc(parts: ^[dynamic]Careful_Part, refused: []Range) -> bool {
	for range in refused {
		found := false
		for &part in parts {
			if part.range == range {
				part.care = .Whole
				found = true
			}
		}
		if !found {
			append(parts, Careful_Part{range, .Words})
		}
	}
	return len(refused) > 0
}

@(private)
spaces_only :: proc(style: Style) -> Style {
	style := style
	style.line_width = 0
	style.keeps_braces = true
	style.keeps_semicolons = true
	style.keeps_last_commas = true
	style.blank_lines_after_control_flow = 0
	return style
}

@(private = "file")
edits_despite_errors :: proc(code: string, style: Style) -> (edits: []Edit, ok: bool) {
	words := significant_words(code, scan(code))
	reindented := apply(code, find_edits(code, scan(code), spaces_only(style), nil, {}, nil))
	if !parses_without_errors(reindented) || !words_mean_the_same(code, reindented, words, nil) {
		return nil, false
	}
	edits = find_edits(code, scan(code), style, nil, {}, nil)
	return edits, words_mean_the_same(reindented, apply(code, edits), significant_words(reindented, scan(reindented)), nil)
}

@(private = "file")
find_edits :: proc(code: string, tokens: []Token, style: Style, selection: Maybe(Range), known: Known, parts: []Careful_Part) -> []Edit {
	state := State {
		code   = code,
		style  = style,
		tokens = tokens,
	}
	if len(state.tokens) == 1 {
		return nil
	}
	first_break := strings.index_byte(code, '\n')
	state.has_carriage_returns = first_break > 0 && code[first_break - 1] == '\r'
	lock_regions(&state, selection, known.error_offsets)
	mark_careful_parts(&state, parts)
	state.space_unit = known.space_unit.? or_else find_space_unit(state.code, state.tokens)
	lay_out_within_width(&state)
	return list_edits(&state)
}

@(private)
lay_out :: proc(state: ^State) {
	state.lines = make([dynamic]Line, 0, len(state.tokens) / 6 + 16)
	state.scopes = make([dynamic]Scope, 0, 32)
	append(&state.scopes, Scope{kind = .File, is_at_start = true})
	for &token, index in state.tokens {
		if token.starts_chunk {
			resize(&state.scopes, 1)
			start_element(&state.scopes[0])
			state.previous = {}
			state.before_previous = {}
		}
		if !token.is_locked && !token.keeps_words && (index == 0 || !state.tokens[index - 1].is_locked) {
			change_optional_tokens(state, index)
		}
		if token.starts_line {
			begin_line(state, index, old_indentation_of(state, index))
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
	previous_end := length_of_byte_order_mark(state.code)
	for token, index in state.tokens {
		old_gap := state.code[previous_end:token.start]
		start := previous_end
		previous_end = int(token.end)
		if token.starts_line {
			line += 1
		}
		if token.is_locked {
			if index > 0 && !state.tokens[index - 1].is_locked && token.line_breaks > 0 {
				append_edit(&edits, start, start + blanks_before_line_break(old_gap), "")
			}
			continue
		}
		if token.is_removed {
			append_edit(&edits, start, int(token.end), "")
			continue
		}
		is_kept := !token.starts_line && token.kind != .EOF && len(old_gap) == int(token.gap) && is_blank(old_gap)
		follows_backslash := token.is_gap_verbatim && token.starts_line && strings.index_byte(old_gap, '\\') >= 0
		if !is_kept && (!token.is_gap_verbatim || follows_backslash) {
			keeps_line_breaks := follows_backslash || index > 0 && state.tokens[index - 1].is_locked
			if keeps_line_breaks && token.line_breaks > 0 {
				kept := strings.last_index_byte(old_gap, '\n') + 1
				start += kept
				old_gap = old_gap[kept:]
			}
			replace_gap(&edits, start, old_gap, gap_before(state, index, state.lines[line].indentation, !keeps_line_breaks))
		}
		if token.gets_comma {
			append_edit(&edits, int(token.end), int(token.end), ",")
		}
	}
	return edits[:]
}

@(private = "file")
blanks_before_line_break :: proc(gap: string) -> int {
	line := strings.trim_suffix(gap[:strings.index_byte(gap, '\n')], "\r")
	return len(line) if strings.trim_left(line, " \t") == "" else 0
}

@(private = "file")
append_edit :: proc(edits: ^[dynamic]Edit, start, end: int, new_text: string) {
	if start == end && new_text == "" {
		return
	}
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
gap_before :: proc(state: ^State, index: int, indentation: Indentation, has_line_breaks: bool) -> string {
	token := state.tokens[index]
	strings.builder_reset(&state.gap)
	line_break := "\r\n" if state.has_carriage_returns else "\n"
	if token.kind == .EOF {
		is_wanted := token.line_breaks > 0 || !state.style.keeps_last_line
		return line_break if has_line_breaks && is_wanted else ""
	}
	if token.starts_line {
		if has_line_breaks {
			for _ in 0 ..< line_breaks_before(state, index) {
				strings.write_string(&state.gap, line_break)
			}
		}
		write_indentation(state, indentation)
	}
	for _ in 0 ..< token.gap {
		strings.write_byte(&state.gap, ' ')
	}
	return strings.to_string(state.gap)
}

@(private)
write_indentation :: proc(state: ^State, indentation: Indentation) {
	for _ in 0 ..< indentation.levels {
		if state.style.indents_with_spaces {
			for _ in 0 ..< state.style.tab_width {
				strings.write_byte(&state.gap, ' ')
			}
		} else {
			strings.write_byte(&state.gap, '\t')
		}
	}
	strings.write_string(&state.gap, indentation.rest)
}

@(private)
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
	breaks := int(token.line_breaks)
	if token.needs_blank_line {
		breaks = max(breaks, min(state.style.blank_lines_after_control_flow, state.style.max_blank_lines) + 1)
	}
	return min(limit, breaks)
}

@(private)
replace_gap :: proc(edits: ^[dynamic]Edit, start: int, old_gap, new_gap: string) {
	if old_gap == new_gap {
		return
	}
	kept_start := strings.prefix_length(old_gap, new_gap)
	kept_end := 0
	for kept_end < min(len(old_gap), len(new_gap)) - kept_start && old_gap[len(old_gap) - 1 - kept_end] == new_gap[len(new_gap) - 1 - kept_end] {
		kept_end += 1
	}
	append_edit(edits, start + kept_start, start + len(old_gap) - kept_end, strings.clone(new_gap[kept_start:len(new_gap) - kept_end]))
}
