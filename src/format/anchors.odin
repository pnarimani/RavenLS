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
link_anchors :: proc(state: ^State, members: ^[dynamic]Member, upper, lower: int) {
	for between in upper + 1 ..= lower {
		first := state.tokens[state.lines[between].first_token]
		if first.line_breaks > 1 || between < lower && first.kind != .Comment {
			return
		}
	}
	for a, anchor in state.lines[upper].anchors {
		b := state.lines[lower].anchors[anchor]
		if a == 0 || b == 0 {
			continue
		}
		link(state, members, a, b, upper, lower, .Left)
		if id := state.tokens[b].column; id != 0 {
			state.columns[id].is_tight = true
		}
	}
}
