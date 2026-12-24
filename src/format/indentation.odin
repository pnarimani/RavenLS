package format

import "core:odin/tokenizer"
import "core:strings"

@(private)
Line :: struct {
	first_token:     i32,
	is_table_row:    bool,
	number_offset:   i32,
	hangs_under:     i32,
	base_line:       i32,
	depth:           i32,
	anchors:         [Anchor]i32,
	old_indentation: string,
	indentation:     Indentation,
	sibling:         i32,
	has_wide_gap:    bool,
	has_column:      bool,
	is_aligned:      bool,
	reached_token:   i32,
	reached_column:  i32,
}

@(private)
Indentation :: struct {
	levels: int,
	rest:   string,
}

@(private)
begin_line :: proc(state: ^State, index: int, old_indentation: string) {
	append(&state.lines, Line{first_token = i32(index), old_indentation = old_indentation})
	line := &state.lines[len(state.lines) - 1]
	is_locked := state.tokens[index].is_locked
	line.indentation = split_indentation(state, old_indentation) if is_locked else indentation_of(state, index, old_indentation)
	scope := &state.scopes[len(state.scopes) - 1]
	line.depth = i32(len(state.scopes))
	if scope.hangs && !is_locked && state.lines[scope.base_line].first_token < scope.first_token {
		line.hangs_under = scope.first_token
		line.base_line = scope.base_line
	}
	line.is_table_row = scope.kind == .Literal && scope.is_at_start && !scope.hangs && line.indentation.rest == ""
	if line.is_table_row && starts_number(state.tokens[index].kind) {
		line.number_offset = spaces_before_number(state, state.lines[scope.base_line].old_indentation, old_indentation)
		if is_locked {
			line.indentation.rest = line.indentation.rest[:max(len(line.indentation.rest) - int(line.number_offset), 0)]
		}
	}
}

@(private = "file")
split_indentation :: proc(state: ^State, old: string) -> (indentation: Indentation) {
	indentation.rest = old
	unit := strings.repeat(" ", state.space_unit) if state.space_unit > 0 else "\t"
	for strings.has_prefix(indentation.rest, unit) {
		indentation.levels += 1
		indentation.rest = indentation.rest[len(unit):]
	}
	if state.space_unit == 0 && is_whole_levels_of_spaces(state.style, indentation.rest) {
		return {indentation.levels + len(indentation.rest) / state.style.tab_width, ""}
	}
	return
}

@(private = "file")
is_whole_levels_of_spaces :: proc(style: Style, rest: string) -> bool {
	return len(rest) % style.tab_width == 0 && strings.trim_left(rest, " ") == ""
}

@(private = "file")
spaces_before_number :: proc(state: ^State, base, old: string) -> i32 {
	if state.space_unit > 0 {
		return i32(max(len(old) - len(base) - state.space_unit, 0))
	}
	return i32(len(old) - len(strings.trim_right(old, " ")))
}

@(private)
starts_number :: proc(kind: tokenizer.Token_Kind) -> bool {
	#partial switch kind {
	case .Integer, .Float, .Sub:
		return true
	}
	return false
}

@(private = "file")
indentation_of :: proc(state: ^State, index: int, old: string) -> Indentation {
	scope := &state.scopes[len(state.scopes) - 1]
	base := &state.lines[scope.base_line]
	next := index
	for state.tokens[next].kind == .Comment {
		next += 1
	}
	kind := state.tokens[index].kind
	if kind == .Comment && old == "" && strings.index_byte(state.code[state.tokens[index].start:state.tokens[index].end], '\n') >= 0 {
		return {}
	}

	if scope.kind == .File {
		if starts_element(state, scope, next) {
			return {}
		}
	} else if scope.hangs {
		return continue_line(state, base, old) if is_closing(kind) else continue_expression(state, base, old)
	} else if is_closing(kind) {
		return base.indentation
	} else if starts_element(state, scope, next) {
		if base.indentation.rest != "" {
			return continue_line(state, base, old)
		}
		return {base.indentation.levels + content_levels(state, scope, index, next, old), ""}
	}

	element := &state.lines[scope.element_line]
	#partial switch kind {
	case .Else, .Open_Brace:
		if scope.kind in STATEMENTS {
			return element.indentation
		}
	}
	return continue_expression(state, element, old)
}

@(private = "file")
continue_expression :: proc(state: ^State, owner: ^Line, old: string) -> Indentation {
	indentation := continue_line(state, owner, old)
	if indentation == owner.indentation && leaves_expression_open(state.previous.kind) {
		indentation.levels += 1
	}
	return indentation
}

@(private = "file")
leaves_expression_open :: proc(kind: tokenizer.Token_Kind) -> bool {
	if is_closing(kind) || kind == .Pointer || kind == .Colon || kind == .Semicolon {
		return false
	}
	#partial switch kind {
	case .B_Operator_Begin ..= .B_Operator_End, .In, .Not_In, .Or_Else:
		return true
	}
	return false
}

@(private = "file")
content_levels :: proc(state: ^State, scope: ^Scope, index, next: int, old: string) -> int {
	if scope.kind != .Switch {
		return 1
	}
	if index == next {
		return 0 if state.tokens[index].kind == .Case else 1
	}
	case_indentation: string
	if state.tokens[next].kind == .Case {
		case_indentation = indentation_in(state.code, state.tokens[next])
	} else if scope.case_line >= 0 {
		case_indentation = state.lines[scope.case_line].old_indentation
	} else {
		return 1
	}
	return 0 if len(old) <= len(case_indentation) else 1
}

@(private = "file")
starts_element :: proc(state: ^State, scope: ^Scope, next: int) -> bool {
	if scope.is_at_start {
		return true
	}
	ends_statement := state.previous.ends_statement || state.previous.role == .Diverging
	if scope.kind not_in OWN_LINES || !ends_statement {
		return false
	}
	#partial switch state.tokens[next].kind {
	case .Else, .Where:
		return false
	case .Open_Brace:
		return scope.header_count == 0 || state.tokens[next].line_breaks > 1
	}
	return true
}

@(private)
end_element_at_line_break :: proc(state: ^State, index: int) {
	scope := &state.scopes[len(state.scopes) - 1]
	if starts_element(state, scope, index) {
		start_element(scope)
	}
}

@(private = "file")
continue_line :: proc(state: ^State, owner: ^Line, old: string) -> Indentation {
	if !strings.has_prefix(old, owner.old_indentation) {
		return owner.indentation
	}
	rest := old[len(owner.old_indentation):]
	if owner.indentation.rest != "" {
		suffix := rest
		if state.style.indents_with_spaces {
			suffix, _ = strings.replace_all(rest, "\t", strings.repeat(" ", state.style.tab_width))
		}
		return {owner.indentation.levels, strings.concatenate({owner.indentation.rest, suffix})}
	}
	levels := owner.indentation.levels
	if state.space_unit > 0 && keeps_its_bytes_as_levels(state, rest) {
		units := split_indentation(state, rest)
		return {levels + units.levels, units.rest}
	}
	for strings.has_prefix(rest, "\t") {
		levels += 1
		rest = rest[1:]
	}
	return {levels, rest}
}

@(private = "file")
keeps_its_bytes_as_levels :: proc(state: ^State, rest: string) -> bool {
	if state.style.indents_with_spaces && state.style.tab_width == state.space_unit {
		return true
	}
	return len(rest) % state.space_unit == 0 && strings.trim_left(rest, " ") == ""
}

space_unit :: proc(code: string) -> int {
	return find_space_unit(code, scan(code))
}

@(private)
find_space_unit :: proc(code: string, tokens: []Token) -> int {
	smallest_before_number := 0
	for token, i in tokens[1:] {
		is_number := starts_number(token.kind)
		if !token.starts_line || tokens[i].kind != .Open_Brace && !(is_number && tokens[i].kind == .Comma) {
			continue
		}
		indentation := indentation_in(code, token)
		if indentation == "" {
			continue
		}
		if strings.trim_left(indentation, " ") != "" {
			return 0
		}
		if !is_number {
			return len(indentation)
		}
		if smallest_before_number == 0 || len(indentation) < smallest_before_number {
			smallest_before_number = len(indentation)
		}
	}
	return smallest_before_number
}

@(private)
indentation_in :: proc(code: string, token: Token) -> string {
	start := token.start
	for start > 0 && (code[start - 1] == ' ' || code[start - 1] == '\t') {
		start -= 1
	}
	return code[start:token.start]
}

@(private)
is_closing :: proc(kind: tokenizer.Token_Kind) -> bool {
	#partial switch kind {
	case .Close_Brace, .Close_Paren, .Close_Bracket:
		return true
	}
	return false
}

@(private)
is_opening :: proc(kind: tokenizer.Token_Kind) -> bool {
	#partial switch kind {
	case .Open_Brace, .Open_Paren, .Open_Bracket:
		return true
	}
	return false
}
