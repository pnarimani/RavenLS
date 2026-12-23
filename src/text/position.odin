package text

import "core:unicode/utf8"

Encoding :: enum {
	Utf16,
	Utf8,
}

Position :: struct {
	line:      u32,
	character: u32,
}

Range :: struct {
	start: Position,
	end:   Position,
}

offset_at :: proc(code: string, lines: []i32, position: Position, encoding: Encoding) -> int {
	if int(position.line) >= len(lines) {
		return len(code)
	}
	start, end := line_span(code, lines, int(position.line))
	line := code[start:end]
	target := int(position.character)

	if encoding == .Utf8 {
		column := min(target, len(line))
		for column > 0 && column < len(line) && !utf8.rune_start(line[column]) {
			column -= 1
		}
		return start + column
	}

	column, units := 0, 0
	for column < len(line) && units < target {
		width, unit_width := character_width(line[column:])
		if units + unit_width > target {
			break
		}
		column += width
		units += unit_width
	}
	return start + column
}

position_at :: proc(code: string, lines: []i32, offset: int, encoding: Encoding) -> Position {
	end := clamp(offset, 0, len(code))
	line := line_at(lines, end)
	before := code[lines[line]:end]
	return {u32(line), length_in(before, encoding)}
}

length_in :: proc(code: string, encoding: Encoding) -> u32 {
	if encoding == .Utf8 {
		return u32(len(code))
	}
	units := 0
	for offset := 0; offset < len(code); {
		width, unit_width := character_width(code[offset:])
		offset += width
		units += unit_width
	}
	return u32(units)
}

range_at :: proc(code: string, lines: []i32, start, end: int, encoding: Encoding) -> Range {
	return {position_at(code, lines, start, encoding), position_at(code, lines, end, encoding)}
}

@(private)
character_width :: #force_inline proc(code: string) -> (bytes, utf16_units: int) {
	if code[0] < utf8.RUNE_SELF {
		return 1, 1
	}
	character, width := utf8.decode_rune_in_string(code)
	return width, 2 if character >= 0x10000 else 1
}
