package format

import "core:strings"

@(private)
note_alignment :: proc(state: ^State, line: ^Line) {
	if line.hangs_under == 0 {
		return
	}
	base := state.lines[line.base_line]
	if !strings.has_prefix(line.old_indentation, base.old_indentation) {
		return
	}
	rest := line.old_indentation[len(base.old_indentation):]
	column := state.tokens[line.hangs_under].old_column - old_start_of(state, base)
	line.is_aligned = len(rest) == int(column) && strings.trim_left(rest, " ") == ""
}

@(private)
old_start_of :: proc(state: ^State, line: Line) -> i32 {
	return state.tokens[line.hangs_under].old_column if line.is_aligned else 0
}

@(private)
start_of :: proc(state: ^State, line: Line) -> i32 {
	if !line.is_aligned {
		return 0
	}
	base := state.lines[line.base_line]
	return start_of(state, base) + column_in_base(state, line)
}

@(private = "file")
column_in_base :: proc(state: ^State, line: Line) -> (column: i32) {
	for token in state.tokens[state.lines[line.base_line].first_token:line.hangs_under] {
		column += token.gap + token.width
	}
	return column + state.tokens[line.hangs_under].gap
}

@(private)
hang_lines :: proc(state: ^State) {
	for &line in state.lines {
		if line.is_aligned && !state.tokens[line.first_token].is_locked {
			base := state.lines[line.base_line].indentation
			line.indentation = {base.levels, strings.concatenate({base.rest, strings.repeat(" ", int(column_in_base(state, line)))})}
		}
	}
}
