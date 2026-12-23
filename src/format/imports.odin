package format

import "core:slice"
import "core:strings"

@(private = "file")
Import_Line :: struct {
	path, text: string,
	start, end: int,
}

@(private)
sorted_edits :: proc(code: string, style: Style) -> (edits: []Edit, ok: bool) {
	groups := import_groups(code)
	if len(groups) == 0 {
		return safe_edits(code, style, nil, {})
	}

	sorted_code := transmute([]byte)strings.clone(code)
	for group in groups {
		at := group[0].start
		for line, i in sorted_by_path(group) {
			at += copy(sorted_code[at:], line.text)
			if i < len(group) - 1 {
				at += copy(sorted_code[at:], code[group[i].end:group[i + 1].start])
			}
		}
	}
	formatted := safe_edits(string(sorted_code), style, nil, {}) or_return

	merged := make([dynamic]Edit, 0, len(formatted) + len(groups))
	next := 0
	for group in groups {
		start, end := group[0].start, group[len(group) - 1].end
		for next < len(formatted) && formatted[next].end < start {
			append(&merged, formatted[next])
			next += 1
		}
		inner := next
		for next < len(formatted) && formatted[next].start <= end {
			next += 1
		}
		first, last := start, end
		if inner < next {
			first = min(first, formatted[inner].start)
			last = max(last, formatted[next - 1].end)
		}
		append_line_edits(&merged, code, first, last, apply_within(string(sorted_code), formatted[inner:next], first, last))
	}
	append(&merged, ..formatted[next:])
	return merged[:], true
}

@(private = "file")
import_groups :: proc(code: string) -> [][]Import_Line {
	state := State {
		code   = code,
		tokens = scan(code),
	}
	lock_regions(&state, nil, nil)
	groups := make([dynamic][]Import_Line)
	group := make([dynamic]Import_Line)
	for index := 0; index < len(state.tokens) - 1; {
		end := index + 1
		for !state.tokens[end].starts_line && state.tokens[end].kind != .EOF {
			end += 1
		}
		line, is_import := import_line(&state, index, end)
		continues := is_import && len(group) > 0 && state.tokens[index].line_breaks == 1
		if !continues {
			finish_group(&groups, &group)
		}
		if is_import && (len(group) > 0 || index == 0 || starts_group(state.tokens[index - 1], state.tokens[index])) {
			append(&group, line)
		}
		index = end
	}
	finish_group(&groups, &group)
	return groups[:]
}

@(private = "file")
starts_group :: proc(before, first: Token) -> bool {
	return before.kind != .Close_Paren || first.line_breaks > 1
}

@(private = "file")
import_line :: proc(state: ^State, start, end: int) -> (line: Import_Line, ok: bool) {
	tokens := state.tokens[start:end]
	if tokens[0].kind != .Import || tokens[0].is_locked || !tokens[0].starts_line {
		return
	}
	line.start = int(tokens[0].start)
	line.end = int(tokens[len(tokens) - 1].end)
	line.text = state.code[line.start:line.end]
	for token, i in tokens {
		#partial switch token.kind {
		case .String:
			line.path = strings.trim(state.code[token.start:token.end], "\"`")
		case .Import:
			if i > 0 {
				return
			}
		case .Ident, .Comment:
		case:
			return
		}
	}
	return line, line.path != "" && strings.index_byte(line.text, '\n') < 0
}

@(private = "file")
finish_group :: proc(groups: ^[dynamic][]Import_Line, group: ^[dynamic]Import_Line) {
	by_path :: proc(a, b: Import_Line) -> bool {
		return a.path < b.path
	}
	if len(group) > 1 && !slice.is_sorted_by(group[:], by_path) {
		append(groups, slice.clone(group[:]))
	}
	clear(group)
}

@(private = "file")
sorted_by_path :: proc(group: []Import_Line) -> []Import_Line {
	sorted := slice.clone(group)
	slice.stable_sort_by(sorted, proc(a, b: Import_Line) -> bool {
		return a.path < b.path
	})
	return sorted
}

@(private = "file")
apply_within :: proc(code: string, edits: []Edit, start, end: int) -> string {
	result := strings.builder_make()
	at := start
	for edit in edits {
		strings.write_string(&result, code[at:edit.start])
		strings.write_string(&result, edit.new_text)
		at = edit.end
	}
	strings.write_string(&result, code[at:end])
	return strings.to_string(result)
}

@(private = "file")
append_line_edits :: proc(edits: ^[dynamic]Edit, code: string, start, end: int, new_text: string) {
	old_lines := strings.split_lines_after(code[start:end])
	new_lines := strings.split_lines_after(new_text)
	if len(old_lines) != len(new_lines) {
		replace_gap(edits, start, code[start:end], new_text)
		return
	}
	at := start
	for line, i in old_lines {
		replace_gap(edits, at, line, new_lines[i])
		at += len(line)
	}
}
