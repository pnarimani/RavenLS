package text

import "core:slice"
import "core:strings"

Edit :: struct {
	range:    Range,
	new_text: string `json:"newText"`,
}

apply_edits :: proc(code: string, edits: []Edit, encoding: Encoding, allocator := context.allocator) -> (result: string, ok: bool) {
	Replacement :: struct {
		start, end: int,
		new_text:   string,
	}

	lines := line_starts(code, context.temp_allocator)
	replacements := make([]Replacement, len(edits), context.temp_allocator)
	for edit, i in edits {
		replacements[i] = {
			start    = offset_at(code, lines, edit.range.start, encoding),
			end      = offset_at(code, lines, edit.range.end, encoding),
			new_text = edit.new_text,
		}
	}
	slice.stable_sort_by(replacements, proc(a, b: Replacement) -> bool {
		return a.start < b.start || a.start == b.start && a.end < b.end
	})

	output := strings.builder_make(0, len(code) + 256, allocator)
	written := 0
	for replacement in replacements {
		if replacement.start < written || replacement.end < replacement.start {
			strings.builder_destroy(&output)
			return "", false
		}
		strings.write_string(&output, code[written:replacement.start])
		strings.write_string(&output, replacement.new_text)
		written = replacement.end
	}
	strings.write_string(&output, code[written:])
	return strings.to_string(output), true
}
