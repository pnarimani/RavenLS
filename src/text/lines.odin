package text

import "../trace"

line_starts :: proc(code: string, allocator := context.allocator) -> []i32 {
	trace.zone("text: line starts")
	starts := make([dynamic]i32, 0, len(code) / 24 + 8, allocator)
	append(&starts, 0)
	append_line_starts(&starts, code, 0, len(code))
	return starts[:]
}

line_at :: proc(lines: []i32, offset: int) -> int {
	low, high := 0, len(lines)
	for high - low > 1 {
		middle := low + (high - low) / 2
		if int(lines[middle]) <= offset {
			low = middle
		} else {
			high = middle
		}
	}
	return low
}

line_span :: proc(code: string, lines: []i32, line: int) -> (start, end: int) {
	start = int(lines[line])
	end = len(code)
	if line + 1 < len(lines) {
		end = int(lines[line + 1])
		if end > start && code[end - 1] == '\n' {
			end -= 1
		}
		if end > start && code[end - 1] == '\r' {
			end -= 1
		}
	}
	return
}

@(private)
append_line_starts :: proc(starts: ^[dynamic]i32, code: string, from, to: int) #no_bounds_check {
	for offset in from ..< to {
		character := code[offset]
		if character > '\r' {
			continue
		}
		if character == '\n' || character == '\r' && (offset + 1 == len(code) || code[offset + 1] != '\n') {
			append(starts, i32(offset + 1))
		}
	}
}
