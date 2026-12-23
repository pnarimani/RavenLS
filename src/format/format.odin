package format

import "core:strings"

Edit :: struct {
	start, end: int,
	new_text:   string,
}

edits_of :: proc(code: string, allocator := context.allocator) -> []Edit {
	context.allocator = allocator
	edits := make([dynamic]Edit)
	tokens := scan(code)
	if len(tokens) == 1 {
		return nil
	}
	previous_end := 0
	for token, i in tokens {
		old_gap := code[previous_end:token.start]
		if !token.is_gap_verbatim {
			new_gap := gap_before(token, old_gap, i == len(tokens) - 1)
			replace_gap(&edits, previous_end, old_gap, new_gap)
		}
		previous_end = int(token.end)
	}
	return edits[:]
}

@(private = "file")
gap_before :: proc(token: Token, old_gap: string, is_last: bool) -> string {
	if token.line_breaks == 0 && !is_last {
		return old_gap
	}
	line_break := "\r\n" if strings.contains(old_gap, "\r\n") else "\n"
	if is_last {
		return line_break
	}
	indentation := old_gap[strings.last_index_byte(old_gap, '\n') + 1:]
	return strings.concatenate({strings.repeat(line_break, int(token.line_breaks)), indentation})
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
