package format

@(private)
Anchor :: enum u8 {
	Sign,
	Type,
	Comment,
}

@(private)
note_anchor :: proc(state: ^State, index: int) {
	token := state.tokens[index]
	if token.starts_line || len(state.lines) == 0 {
		return
	}
	line := &state.lines[len(state.lines) - 1]
	if token.kind == .Comment {
		line.anchors[.Comment] = i32(index) if state.tokens[index + 1].starts_line else 0
		return
	}
	if int(line.depth) != len(state.scopes) {
		return
	}
	scope := &state.scopes[len(state.scopes) - 1]
	if int(scope.element_line) != len(state.lines) - 1 || scope.header_count > 0 {
		return
	}
	#partial switch scope.kind {
	case .File, .Block, .Switch:
		if token.kind == .Colon && scope.colon_count == 0 && state.tokens[index + 1].kind == .Colon && line.anchors[.Sign] == 0 {
			line.anchors[.Sign] = i32(index)
		}
	case .Fields, .Literal, .Parameters:
		if token.kind == .Eq && token.role == .Spaced_Operator && state.previous.kind != .Colon && line.anchors[.Sign] == 0 {
			line.anchors[.Sign] = i32(index)
		}
		if state.previous.kind == .Colon && scope.colon_count == 1 && token.kind != .Eq && line.anchors[.Type] == 0 {
			line.anchors[.Type] = i32(index)
		}
	}
}

@(private)
align_groups :: proc(state: ^State, members: ^[dynamic]Member) {
	group := make([dynamic]i32)
	for anchor in Anchor {
		for line, index in state.lines {
			if line.anchors[anchor] == 0 {
				continue
			}
			if len(group) > 0 && !is_next_in_group(state, int(group[len(group) - 1]), index) {
				align_group(state, members, group[:], anchor)
				clear(&group)
			}
			append(&group, i32(index))
		}
		align_group(state, members, group[:], anchor)
		clear(&group)
	}
}

@(private = "file")
is_next_in_group :: proc(state: ^State, upper, lower: int) -> bool {
	if state.lines[lower].sibling != i32(upper) {
		return false
	}
	for between in upper + 1 ..= lower {
		first := state.tokens[state.lines[between].first_token]
		if line_breaks_before(state, int(state.lines[between].first_token)) > 1 || between < lower && first.kind != .Comment {
			return false
		}
	}
	return true
}

@(private = "file")
align_group :: proc(state: ^State, members: ^[dynamic]Member, group: []i32, anchor: Anchor) {
	for line in group {
		state.tokens[state.lines[line].anchors[anchor]].is_anchor = true
	}
	if len(group) < 2 {
		return
	}
	id := i32(len(state.columns))
	first := state.tokens[state.lines[group[0]].anchors[anchor]]
	column := Column{side = .Left, is_tight = true, old_start = first.old_column, last_member = -1}
	for line in group {
		token := state.lines[line].anchors[anchor]
		state.tokens[token].column = id
		append(members, Member{token, line, column.last_member})
		column.last_member = i32(len(members) - 1)
	}
	append(&state.columns, column)
}
