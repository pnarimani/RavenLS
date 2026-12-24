package format

import "core:odin/tokenizer"
import "core:slice"
import "core:unicode/utf8"

@(private)
Column_Side :: enum u8 {
	Either,
	Left,
	Right,
}

@(private)
Column :: struct {
	side:        Column_Side,
	is_tight:    bool,
	part:        Line_Part,
	old_start:   i32,
	old_end:     i32,
	last_member: i32,
	order:       i32,
}

@(private = "file")
Line_Part :: enum u8 {
	Value,
	Colon,
	Assignment,
	Operator,
	Comment,
}

@(private)
Member :: struct {
	token, line, previous: i32,
}

@(private = "file")
Lines_Above :: struct {
	stack: [dynamic]i32,
}

MAX_SETTLING_PASSES :: 3

@(private = "file")
LONGEST_ASSIGNMENT :: 3

@(private)
line_up :: proc(state: ^State) {
	measure(state, false)
	above := make([dynamic]i32)
	members := make([dynamic]Member)
	state.columns = make([dynamic]Column)
	for pass := 0; ; pass += 1 {
		place_on_columns(state, &above, &members, pass > 0)
		if pass == MAX_SETTLING_PASSES || !has_moved_words(state) {
			return
		}
		measure(state, true)
	}
}

@(private = "file")
place_on_columns :: proc(state: ^State, above: ^[dynamic]i32, members: ^[dynamic]Member, is_again: bool) {
	clear(above)
	clear(members)
	clear(&state.columns)
	append(&state.columns, Column{})
	if state.style.alignment == .Never {
		return
	}
	lines_above := Lines_Above{above^}
	for &line, index in state.lines {
		line.sibling = i32(sibling_above(state, &lines_above, index))
		if line.sibling < 0 && line.is_aligned && state.tokens[line.first_token].kind != .Comment {
			line.sibling = line.base_line
		}
	}
	above^ = lines_above.stack
	if state.style.alignment == .Always {
		align_groups(state, members)
	}
	for &line, index in state.lines {
		if line.sibling >= 0 {
			link_lines(state, members, int(line.sibling), index)
		} else if index > 0 && continues_comment(state, index, is_again) {
			line.indentation = state.lines[index - 1].indentation
			line.is_aligned = state.lines[index - 1].is_aligned
			line.hangs_under = state.lines[index - 1].hangs_under
			line.base_line = state.lines[index - 1].base_line
			link(state, members, line.first_token - 1, line.first_token, index - 1, index, .Left)
		}
	}
	link_distant_lines(state, members)
	place_columns(state, members[:])
}

@(private = "file")
has_moved_words :: proc(state: ^State) -> bool {
	for token in state.tokens {
		if token.gap != token.old_gap && !token.is_locked && !token.is_removed {
			return true
		}
	}
	return false
}

@(private = "file")
measure :: proc(state: ^State, is_again: bool) {
	is_ascii := true
	for character in transmute([]byte)state.code {
		is_ascii &&= character < utf8.RUNE_SELF
	}
	column: i32
	line := -1
	for &token, index in state.tokens {
		placed := token.gap
		token.column = 0
		token.is_anchor = false
		if token.starts_line {
			line += 1
			state.lines[line].has_wide_gap = false
			state.lines[line].has_column = false
			state.lines[line].reached_token = 0
			token.old_gap = placed if is_again && !token.is_locked else state.lines[line].number_offset
			token.gap = 0
			if !is_again || !state.lines[line].is_aligned {
				note_alignment(state, &state.lines[line])
			}
			column = old_start_of(state, state.lines[line]) + token.old_gap
		} else {
			if is_again {
				token.old_gap = placed
			} else {
				token.old_gap = 1 if token.line_breaks > 0 else expanded_width(state, state.code[state.tokens[index - 1].end:token.start], column)
			}
			column += token.old_gap
			switch token.space {
			case .None:
				token.gap = 0
			case .One:
				token.gap = 1
			case .As_Written:
				is_kept := token.kind == .Comment || state.tokens[index - 1].kind == .Comment || token.is_gap_verbatim
				is_kept &&= state.style.alignment != .Never || token.is_gap_verbatim
				token.gap = token.old_gap if is_kept else min(token.old_gap, 1)
			}
		}
		token.old_column = column
		if is_wide_at(state, i32(index)) {
			state.lines[line].has_wide_gap = true
		}
		column += width_of(state.code[token.start:token.end], is_ascii)
		token.width = column - token.old_column
		if token.is_locked && !token.starts_line {
			token.gap = token.old_gap
		}
		if token.gets_comma {
			token.width += 1
		} else if token.is_removed {
			token.width = 0
			token.gap = 0
		}
	}
	if state.style.alignment != .Never {
		keep_padding(state)
	}
}

@(private = "file")
keep_padding :: proc(state: ^State) {
	for line, number in state.lines {
		for index in line.first_token + 1 ..< end_of_line(state, number) {
			token := &state.tokens[index]
			opener := state.tokens[index - 1]
			if token.space != .None || token.old_gap == 0 || is_closing(token.kind) || opener.kind != .Open_Paren && opener.kind != .Open_Bracket {
				continue
			}
			if is_padded_at(state, number - 1, opener.old_column) || is_padded_at(state, number + 1, opener.old_column) {
				token.gap = token.old_gap
			}
		}
	}
}

@(private = "file")
is_padded_at :: proc(state: ^State, line: int, column: i32) -> bool {
	if line < 0 || line >= len(state.lines) {
		return false
	}
	end := end_of_line(state, line)
	index := first_at_column(state, state.lines[line].first_token, end, column)
	if index + 1 >= end || state.tokens[index].old_column != column {
		return false
	}
	kind, next := state.tokens[index].kind, state.tokens[index + 1]
	return (kind == .Open_Paren || kind == .Open_Bracket) && !is_closing(next.kind) && (next.old_gap > 0 || next.kind == .Open_Paren)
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
	depth := depth_of(state, line.indentation)
	for len(above.stack) > 0 {
		top := above.stack[len(above.stack) - 1]
		top_indentation := state.lines[top].indentation
		if depth_of(state, top_indentation) < depth {
			break
		}
		if depth_of(state, top_indentation) == depth {
			above.stack[len(above.stack) - 1] = i32(index)
			return int(top) if top_indentation == line.indentation else -1
		}
		pop(&above.stack)
	}
	append(&above.stack, i32(index))
	return -1
}

@(private = "file")
depth_of :: proc(state: ^State, indentation: Indentation) -> int {
	return indentation.levels * state.style.tab_width + len(indentation.rest)
}

@(private = "file")
continues_comment :: proc(state: ^State, index: int, is_again: bool) -> bool {
	line := state.lines[index]
	token := &state.tokens[line.first_token]
	above := state.tokens[line.first_token - 1]
	if token.kind != .Comment || above.kind != .Comment || line_breaks_before(state, int(line.first_token)) > 1 || above.old_column == 0 {
		return false
	}
	position := token.old_gap
	if !is_again {
		position = expanded_width(state, line.old_indentation, 0) - expanded_width(state, state.lines[index - 1].old_indentation, 0)
	}
	position += old_start_of(state, state.lines[index - 1])
	if position != above.old_column {
		return false
	}
	token.old_column = position
	token.old_gap = position
	return true
}

@(private = "file")
expanded_width :: proc(state: ^State, gap: string, start: i32) -> i32 {
	tab_width := i32(state.style.tab_width)
	column := start
	for character in transmute([]byte)gap {
		column += tab_width - column % tab_width if character == '\t' else 1
	}
	return column - start
}

@(private = "file")
first_cell :: proc(state: ^State, line: int) -> i32 {
	first := state.lines[line].first_token
	return first if state.lines[line].is_table_row && starts_number(state.tokens[first].kind) else first + 1
}

@(private = "file")
link_lines :: proc(state: ^State, members: ^[dynamic]Member, upper, lower: int) {
	if !state.lines[upper].has_wide_gap && !state.lines[lower].has_wide_gap && !state.lines[upper].has_column {
		return
	}
	a, b := first_cell(state, upper), first_cell(state, lower)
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
			if is_aligned_at(state, a, b) && have_same_part(state, a, b) {
				link(state, members, a, b, upper, lower, .Left)
			}
			a += 1
			b += 1
		}
	}
	link_right_sides(state, members, upper, lower)
}

@(private = "file")
is_aligned_at :: proc(state: ^State, a, b: i32) -> bool {
	return is_wide_at(state, a) || is_wide_at(state, b) || state.tokens[a].column != 0 && could_line_up(state.tokens[b])
}

@(private = "file")
could_line_up :: proc(token: Token) -> bool {
	return token.old_gap == 1 || token.starts_line
}

@(private = "file")
have_same_part :: proc(state: ^State, a, b: i32) -> bool {
	left, right := state.tokens[a], state.tokens[b]
	is_same_part := part_of(left.kind) == part_of(right.kind) || starts_declaring(state, a) && part_of(right.kind) == .Assignment || starts_declaring(state, b) && part_of(left.kind) == .Assignment
	if left.is_anchor || right.is_anchor || left.is_removed || right.is_removed || !is_same_part || left.kind == .Close_Paren || left.kind == .Close_Bracket {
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
gap_index :: proc(state: ^State, index: i32) -> i32 {
	token := state.tokens[index]
	is_second_half := token.kind == .Eq && token.space == .None && index > 0 && state.tokens[index - 1].kind == .Colon
	return index - 1 if is_second_half else index
}

@(private = "file")
is_spaced_assignment :: proc(state: ^State, index: i32) -> bool {
	return part_of(state.tokens[index].kind) == .Assignment && state.tokens[gap_index(state, index)].old_gap > 0
}

@(private = "file")
starts_declaring :: proc(state: ^State, index: i32) -> bool {
	return state.tokens[index].kind == .Colon && gap_index(state, index + 1) == index
}

@(private = "file")
is_wide_at :: proc(state: ^State, at: i32) -> bool {
	index := gap_index(state, at)
	token := state.tokens[index]
	if token.starts_line {
		return token.old_gap > 0
	}
	return token.old_gap > 1 || token.old_gap > token.gap && state.tokens[index - 1].kind == .Open_Brace && !is_closing(token.kind)
}

@(private = "file")
separates_cells :: proc(state: ^State, index: i32) -> bool {
	#partial switch state.tokens[index - 1].kind {
	case .Comma, .Open_Brace, .Open_Paren, .Open_Bracket, .If:
		return true
	case .Eq, .Case, .Add ..= .Mul_Mul:
		#partial switch state.tokens[index].kind {
		case .Integer, .Float, .Sub:
			return true
		}
	}
	return false
}

MAX_DISTANCE :: 16

@(private = "file")
link_distant_lines :: proc(state: ^State, members: ^[dynamic]Member) {
	for line, number in state.lines {
		if !line.has_wide_gap {
			continue
		}
		for index in line.first_token + 1 ..< end_of_line(state, number) {
			token := state.tokens[index]
			if token.column != 0 || token.old_gap < 2 {
				continue
			}
			search: for distance in 1 ..= MAX_DISTANCE {
				for other in ([?]int{number - distance, number + distance}) {
					if other < 0 || other >= len(state.lines) || state.lines[other].indentation != line.indentation {
						continue
					}
					if link_to_line(state, members, index, number, other) {
						break search
					}
				}
			}
		}
	}
}

@(private = "file")
link_to_line :: proc(state: ^State, members: ^[dynamic]Member, index: i32, line, other_line: int) -> bool {
	token := state.tokens[index]
	end := end_of_line(state, other_line)
	other := first_at_column(state, state.lines[other_line].first_token + 1, end, token.old_column)
	if other >= end || state.tokens[other].old_column != token.old_column || !have_same_part(state, other, index) || !is_closing(token.kind) && state.tokens[other - 1].kind != state.tokens[index - 1].kind {
		return false
	}
	link(state, members, other, index, other_line, line, .Left)
	return state.tokens[index].column != 0
}

@(private = "file")
link_right_sides :: proc(state: ^State, members: ^[dynamic]Member, upper, lower: int) {
	a, b := first_cell(state, upper), first_cell(state, lower)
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
			starts_differ := state.tokens[a].old_column != state.tokens[b].old_column
			is_free := !state.tokens[a].is_anchor && !state.tokens[b].is_anchor
			follow_separators := separates_cells(state, a) && separates_cells(state, b)
			are_assignments := is_spaced_assignment(state, a) && is_spaced_assignment(state, b)
			if is_free && state.tokens[b].column == 0 && (starts_differ && follow_separators || are_assignments) && is_aligned_at(state, a, b) {
				link(state, members, a, b, upper, lower, .Right)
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
		case .Comma, .Close_Brace, .Close_Paren, .Close_Bracket, .Colon, .Eq, .B_Assign_Op_Begin ..= .B_Assign_Op_End, .Comment, .Semicolon:
			return end, index
		}
		if state.tokens[index].old_gap > 1 {
			return end, index
		}
		#partial switch token.kind {
		case .Comma, .Open_Brace, .Open_Paren, .Open_Bracket, .Colon, .Eq, .B_Assign_Op_Begin ..= .B_Assign_Op_End:
			return end, index
		}
	}
}

@(private = "file")
cell_end_at :: proc(state: ^State, index: i32, line: int) -> i32 {
	end, _ := cell_end(state, index, end_of_line(state, line))
	return end
}

@(private = "file")
link :: proc(state: ^State, members: ^[dynamic]Member, a, b: i32, upper, lower: int, wanted_side: Column_Side) {
	left := &state.tokens[a]
	right := &state.tokens[b]
	if right.column != 0 {
		return
	}
	part := part_of(left.kind)
	end := cell_end_at(state, a, upper)
	side := wanted_side
	ends_together := end == cell_end_at(state, b, lower)
	if part == .Assignment && ends_together {
		is_plain := left.old_column == right.old_column && gap_index(state, a) == a && gap_index(state, b) == b
		side = .Either if is_plain else .Right
	} else if side == .Left && part == .Value && ends_together {
		side = .Either
	}
	if left.column == 0 {
		left.column = i32(len(state.columns))
		append(&state.columns, Column{side = side, part = part, old_start = left.old_column, old_end = end, last_member = i32(len(members))})
		append(members, Member{a, i32(upper), -1})
		state.lines[upper].has_column = true
		link_lines_above(state, members, left.column, upper)
	}
	column := &state.columns[left.column]
	is_neighbour := state.lines[lower].sibling == i32(upper)
	if !is_neighbour && has_member_in(state, lower, left.column) {
		return
	}
	if column.side == .Either {
		column.side = side
	} else if side != .Either && side != column.side {
		return
	}
	right.column = left.column
	state.lines[lower].has_column = true
	append(members, Member{b, i32(lower), column.last_member})
	column.last_member = i32(len(members) - 1)
}

@(private = "file")
has_member_in :: proc(state: ^State, line: int, column: i32) -> bool {
	for token in state.tokens[state.lines[line].first_token:end_of_line(state, line)] {
		if token.column == column {
			return true
		}
	}
	return false
}

@(private = "file")
link_lines_above :: proc(state: ^State, members: ^[dynamic]Member, id: i32, start: int) {
	column := &state.columns[id]
	for line := state.lines[start].sibling; line >= 0; line = state.lines[line].sibling {
		found := false
		for index in first_candidate(state, int(line), column^) ..< end_of_line(state, int(line)) {
			token := &state.tokens[index]
			if token.old_column > max(column.old_start, column.old_end) {
				break
			}
			if !could_line_up(token^) || token.column != 0 || token.is_anchor || token.is_removed || part_of(token.kind) != column.part {
				continue
			}
			starts_there := column.side != .Right && token.old_column == column.old_start
			is_cell := column.part == .Assignment || column.part == .Value && separates_cells(state, index)
			ends_there := column.side != .Left && is_cell && cell_end_at(state, index, int(line)) == column.old_end
			if starts_there || ends_there {
				if column.side == .Either && starts_there != ends_there {
					column.side = .Left if starts_there else .Right
				}
				token.column = id
				state.lines[line].has_column = true
				append(members, Member{index, line, column.last_member})
				column.last_member = i32(len(members) - 1)
				found = true
				break
			}
		}
		if !found {
			return
		}
	}
}

@(private = "file")
first_at_column :: proc(state: ^State, start, end, column: i32) -> i32 {
	low, high := start, end
	for low < high {
		middle := (low + high) / 2
		if state.tokens[middle].old_column < column {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return low
}

@(private = "file")
first_candidate :: proc(state: ^State, line: int, column: Column) -> i32 {
	start, end := first_cell(state, line), end_of_line(state, line)
	found := first_at_column(state, start, end, column.old_start)
	if column.side == .Left {
		return found
	}
	if column.part == .Assignment {
		return first_at_column(state, start, end, column.old_end - LONGEST_ASSIGNMENT)
	}
	cell := first_at_column(state, start, end, column.old_end) - 1
	for cell > start && !separates_cells(state, cell) {
		cell -= 1
	}
	return max(min(cell, found), start)
}

@(private = "file")
cell_width :: proc(state: ^State, member: Member, column: Column) -> i32 {
	if column.side != .Right {
		return 0
	}
	width: i32
	for token, i in state.tokens[member.token:] {
		if i > 0 {
			width += token.gap
		}
		width += token.width
		if token.old_column + token.width >= column.old_end {
			break
		}
	}
	return width
}

MAX_ORDER_PASSES :: 16

@(private = "file")
order_columns :: proc(state: ^State) {
	for &column in state.columns {
		column.order = column.old_end if column.side == .Right else column.old_start
	}
	if state.style.alignment != .Always {
		return
	}
	for _ in 0 ..< MAX_ORDER_PASSES {
		has_changed := false
		last := i32(0)
		for token in state.tokens {
			if token.starts_line {
				last = 0
			}
			if token.column == 0 {
				continue
			}
			column := &state.columns[token.column]
			if column.order <= last {
				column.order = last + 1
				has_changed = true
			}
			last = column.order
		}
		if !has_changed {
			return
		}
	}
}

@(private = "file")
place_columns :: proc(state: ^State, members: []Member) {
	order := make([]i32, len(state.columns) - 1)
	for &index, i in order {
		index = i32(i) + 1
	}
	columns := state.columns[:]
	order_columns(state)
	context.user_ptr = &columns
	slice.sort_by(order, proc(a, b: i32) -> bool {
		columns := (^[]Column)(context.user_ptr)^
		return columns[a].order < columns[b].order
	})
	for id in order {
		column := columns[id]
		furthest, smallest_gap := i32(0), max(i32)
		locked_position := i32(-1)
		for at := column.last_member; at >= 0; at = members[at].previous {
			member := members[at]
			member.token = gap_index(state, member.token)
			token := state.tokens[member.token]
			starts_line := member.token == state.lines[member.line].first_token && token.kind != .Comment
			if token.is_locked {
				locked_position = position_before(state, member) + token.gap + cell_width(state, member, column)
				continue
			}
			furthest = max(furthest, position_before(state, member) + cell_width(state, member, column))
			smallest_gap = min(smallest_gap, 0 if starts_line else 1 if column.is_tight else max(token.old_gap, token.gap))
		}
		for at := column.last_member; at >= 0; at = members[at].previous {
			member := members[at]
			member.token = gap_index(state, member.token)
			if state.tokens[member.token].is_locked || state.tokens[member.token - 1].role == .Dense_Operator {
				continue
			}
			position := locked_position if locked_position >= 0 else furthest + smallest_gap
			gap := position - position_before(state, member) - cell_width(state, member, column)
			token := &state.tokens[member.token]
			token.gap = max(gap, min(token.gap, 1))
		}
	}
}

@(private = "file")
position_before :: proc(state: ^State, member: Member) -> i32 {
	line := &state.lines[member.line]
	if line.reached_token == 0 || line.reached_token > member.token {
		line.reached_token = line.first_token
		line.reached_column = start_of(state, line^)
	}
	for line.reached_token < member.token {
		token := state.tokens[line.reached_token]
		line.reached_column += token.gap + token.width
		line.reached_token += 1
	}
	return line.reached_column
}
