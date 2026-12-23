package format

import "core:odin/tokenizer"
import "core:slice"
import "core:unicode/utf8"

TAB_WIDTH :: 4

@(private)
Column_Side :: enum u8 {
	Left,
	Right,
}

@(private)
Column :: struct {
	side:         Column_Side,
	old_position: i32,
	last_member:  i32,
}

@(private = "file")
Line_Part :: enum u8 {
	Value,
	Colon,
	Assignment,
	Operator,
	Comment,
}

@(private = "file")
Member :: struct {
	token, line, previous: i32,
}

@(private = "file")
Lines_Above :: struct {
	stack: [dynamic]i32,
}

@(private)
line_up :: proc(state: ^State) {
	measure(state)
	members := make([dynamic]Member)
	state.columns = make([dynamic]Column)
	append(&state.columns, Column{})
	above := Lines_Above{make([dynamic]i32)}
	for &line, index in state.lines {
		line.sibling = i32(sibling_above(state, &above, index))
		if line.sibling >= 0 {
			link_lines(state, &members, int(line.sibling), index)
		} else if index > 0 && continues_comment(state, index) {
			line.indentation = state.lines[index - 1].indentation
			link(state, &members, line.first_token - 1, line.first_token, index - 1, index, .Left, state.tokens[line.first_token].old_column)
		}
	}
	place_columns(state, members[:])
}

@(private = "file")
measure :: proc(state: ^State) {
	is_ascii := true
	for character in transmute([]byte)state.code {
		is_ascii &&= character < utf8.RUNE_SELF
	}
	column: i32
	for &token, index in state.tokens {
		if token.line_breaks > 0 || index == 0 {
			column = 0
			token.old_gap = 0
			token.gap = 0
		} else {
			token.old_gap = expanded_width(state.code[state.tokens[index - 1].end:token.start], column)
			column += token.old_gap
			switch token.space {
			case .None:
				token.gap = 0
			case .One:
				token.gap = 1
			case .As_Written:
				is_kept := token.kind == .Comment || state.tokens[index - 1].kind == .Comment || token.is_gap_verbatim
				token.gap = token.old_gap if is_kept else min(token.old_gap, 1)
			}
		}
		token.old_column = column
		column += width_of(state.code[token.start:token.end], is_ascii)
		token.width = column - token.old_column
	}
}

@(private = "file")
width_of :: proc(text: string, is_ascii: bool) -> i32 {
	return i32(len(text)) if is_ascii else i32(utf8.rune_count_in_string(text))
}

@(private = "file")
end_of_line :: proc(state: ^State, line: int) -> i32 {
	return state.lines[line + 1].first_token if line + 1 < len(state.lines) else i32(len(state.tokens) - 1)
}

@(private = "file")
sibling_above :: proc(state: ^State, above: ^Lines_Above, index: int) -> int {
	line := state.lines[index]
	first := state.tokens[line.first_token]
	if is_closing(first.kind) || first.kind == .Comment || first.kind == .EOF {
		return -1
	}
	depth := len(line.old_indentation)
	for len(above.stack) > 0 {
		top := above.stack[len(above.stack) - 1]
		top_indentation := state.lines[top].old_indentation
		if len(top_indentation) < depth {
			break
		}
		if len(top_indentation) == depth {
			above.stack[len(above.stack) - 1] = i32(index)
			return int(top) if top_indentation == line.old_indentation else -1
		}
		pop(&above.stack)
	}
	append(&above.stack, i32(index))
	return -1
}

@(private = "file")
continues_comment :: proc(state: ^State, index: int) -> bool {
	line := state.lines[index]
	token := &state.tokens[line.first_token]
	above := state.tokens[line.first_token - 1]
	if token.kind != .Comment || above.kind != .Comment || token.line_breaks > 1 || above.old_column == 0 {
		return false
	}
	position := expanded_width(line.old_indentation, 0) - expanded_width(state.lines[index - 1].old_indentation, 0)
	if position != above.old_column {
		return false
	}
	token.old_column = position
	token.old_gap = position
	return true
}

@(private = "file")
expanded_width :: proc(gap: string, start: i32) -> i32 {
	column := start
	for character in transmute([]byte)gap {
		column += TAB_WIDTH - column % TAB_WIDTH if character == '\t' else 1
	}
	return column - start
}

@(private = "file")
link_lines :: proc(state: ^State, members: ^[dynamic]Member, upper, lower: int) {
	a := state.lines[upper].first_token + 1
	b := state.lines[lower].first_token + 1
	a_end := end_of_line(state, upper)
	b_end := end_of_line(state, lower)
	for a < a_end && b < b_end {
		left := &state.tokens[a]
		right := &state.tokens[b]
		if left.old_column < right.old_column {
			a += 1
		} else if left.old_column > right.old_column {
			b += 1
		} else {
			is_wide := left.old_gap > 1 || right.old_gap > 1 || left.column != 0 && state.columns[left.column].side == .Left && right.old_gap == 1
			if is_wide && have_same_part(state, a, b) {
				link(state, members, a, b, upper, lower, .Left, left.old_column)
			}
			a += 1
			b += 1
		}
	}
	link_right_sides(state, members, upper, lower)
}

@(private = "file")
have_same_part :: proc(state: ^State, a, b: i32) -> bool {
	left, right := state.tokens[a], state.tokens[b]
	if part_of(left.kind) != part_of(right.kind) {
		return false
	}
	is_first_colon := left.kind == .Colon && state.tokens[a - 1].kind != .Colon && state.tokens[b - 1].kind != .Colon
	return is_first_colon || left.old_gap > 0 && right.old_gap > 0
}

@(private = "file")
part_of :: proc(kind: tokenizer.Token_Kind) -> Line_Part {
	#partial switch kind {
	case .Comment:
		return .Comment
	case .Colon:
		return .Colon
	case .Eq, .B_Assign_Op_Begin ..= .B_Assign_Op_End:
		return .Assignment
	case .Mul, .Quo, .Mod, .Or, .Shl, .Shr, .Cmp_And, .Cmp_Or, .B_Comparison_Begin ..= .B_Comparison_End, .If, .Else, .When, .In, .Or_Else:
		return .Operator
	}
	return .Value
}

@(private = "file")
separates_cells :: proc(kind: tokenizer.Token_Kind) -> bool {
	#partial switch kind {
	case .Comma, .Open_Brace, .Open_Paren, .Open_Bracket:
		return true
	}
	return false
}

@(private = "file")
link_right_sides :: proc(state: ^State, members: ^[dynamic]Member, upper, lower: int) {
	a := state.lines[upper].first_token + 1
	b := state.lines[lower].first_token + 1
	a_end := end_of_line(state, upper)
	b_end := end_of_line(state, lower)
	for a < a_end && b < b_end {
		upper_end, next_a := cell_end(state, a, a_end)
		lower_end, next_b := cell_end(state, b, b_end)
		if upper_end < lower_end {
			a = next_a
		} else if upper_end > lower_end {
			b = next_b
		} else {
			left := &state.tokens[a]
			right := &state.tokens[b]
			is_wide := left.old_gap > 1 || right.old_gap > 1
			follow_separators := separates_cells(state.tokens[a - 1].kind) && separates_cells(state.tokens[b - 1].kind)
			if left.old_column != right.old_column && is_wide && right.column == 0 && follow_separators {
				link(state, members, a, b, upper, lower, .Right, upper_end)
			}
			a = next_a
			b = next_b
		}
	}
}

@(private = "file")
cell_end :: proc(state: ^State, start, line_end: i32) -> (end: i32, next: i32) {
	index := start
	for {
		token := state.tokens[index]
		end = token.old_column + token.width
		index += 1
		if index >= line_end {
			return end, line_end
		}
		#partial switch state.tokens[index].kind {
		case .Comma, .Close_Brace, .Close_Paren, .Close_Bracket, .Colon, .Eq, .Comment, .Semicolon:
			return end, index
		}
		if state.tokens[index].old_gap > 1 {
			return end, index
		}
		#partial switch token.kind {
		case .Comma, .Open_Brace, .Open_Paren, .Open_Bracket, .Colon, .Eq:
			return end, index
		}
	}
}

@(private = "file")
link :: proc(state: ^State, members: ^[dynamic]Member, a, b: i32, upper, lower: int, side: Column_Side, position: i32) {
	left := &state.tokens[a]
	right := &state.tokens[b]
	if left.column != 0 && state.columns[left.column].side != side {
		return
	}
	if left.column == 0 {
		left.column = i32(len(state.columns))
		append(&state.columns, Column{side, position, i32(len(members))})
		append(members, Member{a, i32(upper), -1})
		if side == .Left {
			link_lines_above(state, members, left.column, upper)
		}
	}
	right.column = left.column
	column := &state.columns[left.column]
	append(members, Member{b, i32(lower), column.last_member})
	column.last_member = i32(len(members) - 1)
}

@(private = "file")
link_lines_above :: proc(state: ^State, members: ^[dynamic]Member, id: i32, start: int) {
	column := &state.columns[id]
	part := part_of(state.tokens[members[column.last_member].token].kind)
	for line := state.lines[start].sibling; line >= 0; line = state.lines[line].sibling {
		found := false
		for index in state.lines[line].first_token + 1 ..< end_of_line(state, int(line)) {
			token := &state.tokens[index]
			if token.old_column == column.old_position && token.old_gap == 1 && token.column == 0 && part_of(token.kind) == part {
				token.column = id
				append(members, Member{index, line, column.last_member})
				column.last_member = i32(len(members) - 1)
				found = true
			}
			if token.old_column >= column.old_position {
				break
			}
		}
		if !found {
			return
		}
	}
}

@(private = "file")
cell_width :: proc(state: ^State, member: Member, side: Column_Side, old_end: i32) -> i32 {
	if side == .Left {
		return 0
	}
	width: i32
	for token, i in state.tokens[member.token:] {
		if i > 0 {
			width += token.gap
		}
		width += token.width
		if token.old_column + token.width >= old_end {
			break
		}
	}
	return width
}

@(private = "file")
place_columns :: proc(state: ^State, members: []Member) {
	order := make([]i32, len(state.columns) - 1)
	for &index, i in order {
		index = i32(i) + 1
	}
	columns := state.columns[:]
	context.user_ptr = &columns
	slice.sort_by(order, proc(a, b: i32) -> bool {
		columns := (^[]Column)(context.user_ptr)^
		return columns[a].old_position < columns[b].old_position
	})
	for id in order {
		column := columns[id]
		furthest, smallest_gap := i32(0), max(i32)
		for at := column.last_member; at >= 0; at = members[at].previous {
			member := members[at]
			end := position_before(state, member) + cell_width(state, member, column.side, column.old_position)
			furthest = max(furthest, end)
			smallest_gap = min(smallest_gap, state.tokens[member.token].old_gap)
		}
		for at := column.last_member; at >= 0; at = members[at].previous {
			member := members[at]
			token := &state.tokens[member.token]
			end := position_before(state, member) + cell_width(state, member, column.side, column.old_position)
			token.gap = furthest + smallest_gap - end
		}
	}
}

@(private = "file")
position_before :: proc(state: ^State, member: Member) -> i32 {
	line := &state.lines[member.line]
	if line.reached_token == 0 {
		line.reached_token = line.first_token
	}
	for line.reached_token < member.token {
		token := state.tokens[line.reached_token]
		line.reached_column += token.gap + token.width
		line.reached_token += 1
	}
	return line.reached_column
}
