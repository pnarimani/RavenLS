package format

@(private)
Window :: struct {
	code:  string,
	start: int,
	style: Style,
	known: Known,
}

LINES_AROUND :: 32

@(private)
window_around :: proc(code: string, tokens: []Token, place: Range, style: Style, known: Known) -> (window: Window) {
	range := lines_around(code, place)
	start, end := 0, len(code)
	is_broken := len(known.error_offsets) > 0
	depth := 0
	for token, i in tokens {
		if (is_broken || depth == 0) && i > 0 && starts_chunk(code, tokens, i) {
			if int(token.start) <= range.start {
				start = int(token.start)
			} else if int(token.start) >= range.end {
				end = int(token.start)
				break
			}
		}
		if is_opening(token.kind) {
			depth += 1
		} else if is_closing(token.kind) {
			depth -= 1
		}
	}

	errors := make([dynamic]int)
	for offset in known.error_offsets {
		if offset >= start && offset < end {
			append(&errors, offset - start)
		}
	}
	if is_broken && len(errors) == 0 {
		append(&errors, max(int))
	}
	window = {code[start:end], start, style, {tree = nil, error_offsets = errors[:], space_unit = find_space_unit(code, tokens)}}
	follow_file_indentation(&window.style, code, tokens, window.known.space_unit.?)
	return
}

@(private = "file")
lines_around :: proc(code: string, place: Range) -> (range: Range) {
	range = place
	for lines := 0; range.start > 0 && lines <= LINES_AROUND; {
		range.start -= 1
		lines += int(code[range.start] == '\n')
	}
	for lines := 0; range.end < len(code) && lines <= LINES_AROUND; {
		lines += int(code[range.end] == '\n')
		range.end += 1
	}
	return
}

@(private = "file")
follow_file_indentation :: proc(style: ^Style, code: string, tokens: []Token, space_unit: int) {
	if space_unit > 0 {
		style.indents_with_spaces = true
		style.tab_width = space_unit
		return
	}
	for token in tokens {
		if token.starts_line && token.start > 0 && code[token.start - 1] == '\t' {
			style.indents_with_spaces = false
			return
		}
	}
}

@(private)
edits_in_window :: proc(window: Window, place: Range) -> (edits: []Edit, ok: bool) {
	selection := Range{place.start - window.start, place.end - window.start}
	edits, ok = safe_edits(window.code, window.style, selection, window.known)
	for &edit in edits {
		edit.start += window.start
		edit.end += window.start
	}
	return
}
