package text

import "../trace"

Buffer :: struct {
	content: [dynamic]byte,
	lines:   [dynamic]i32,
}

destroy_buffer :: proc(buffer: ^Buffer) {
	delete(buffer.content)
	delete(buffer.lines)
}

content :: proc(buffer: Buffer) -> string {
	return string(buffer.content[:])
}

set_content :: proc(buffer: ^Buffer, code: string) {
	trace.zone("text: set content")
	clear(&buffer.content)
	append(&buffer.content, code)
	clear(&buffer.lines)
	append(&buffer.lines, 0)
	append_line_starts(&buffer.lines, code, 0, len(code))
}

replace :: proc(buffer: ^Buffer, start, end: int, new_text: string) {
	trace.zone("text: replace")
	first_changed := max(1, line_at(buffer.lines[:], start - 1) + 1)
	first_kept := line_at(buffer.lines[:], end) + 1

	splice(&buffer.content, start, end, transmute([]byte)new_text)

	new_starts := make([dynamic]i32, 0, 16, context.temp_allocator)
	append_line_starts(&new_starts, content(buffer^), max(0, start - 1), start + len(new_text))
	splice(&buffer.lines, first_changed, max(first_changed, first_kept), new_starts[:])

	shift := i32(len(new_text) - (end - start))
	if shift != 0 {
		for &line in buffer.lines[first_changed + len(new_starts):] {
			line += shift
		}
	}
}

@(private = "file")
splice :: proc(array: ^[dynamic]$T, start, end: int, replacement: []T) {
	tail_length := len(array) - end
	new_end := start + len(replacement)
	if new_end > end {
		resize(array, new_end + tail_length)
	}
	copy(array[new_end:][:tail_length], array[end:][:tail_length])
	resize(array, new_end + tail_length)
	copy(array[start:], replacement)
}
