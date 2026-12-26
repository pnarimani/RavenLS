package refactor

import "../syntax"
import "core:strings"

remove_lines :: proc(plan: ^Plan, file: ^syntax.File, start, end: int) {
	code := file.text
	line_start := start
	for line_start > 0 && (code[line_start - 1] == ' ' || code[line_start - 1] == '\t') {
		line_start -= 1
	}
	begins_line := line_start == 0 || code[line_start - 1] == '\n'
	after := end
	for after < len(code) && (code[after] == ';' || code[after] == ' ' || code[after] == '\t') {
		after += 1
	}
	if after < len(code) && code[after] == '\r' {
		after += 1
	}
	ends_line := after >= len(code) || code[after] == '\n'
	if !ends_line {
		replace(plan, file, start, after, "")
		return
	}
	if !begins_line {
		replace(plan, file, len(strings.trim_right(code[:start], " \t;")), end, "")
		return
	}
	after = min(after + 1, len(code))
	if is_blank_before(code, line_start) {
		switch {
		case is_blank_line(code, after):
			for after < len(code) && code[after] != '\n' {
				after += 1
			}
			after = min(after + 1, len(code))
		case is_closing(code, after):
			line_start -= 1
			for line_start > 0 && code[line_start - 1] != '\n' {
				line_start -= 1
			}
		}
	}
	replace(plan, file, line_start, after, "")
}

@(private = "file")
is_blank_before :: proc(code: string, line_start: int) -> bool {
	if line_start == 0 {
		return false
	}
	previous := line_start - 1
	for previous > 0 && (code[previous - 1] == ' ' || code[previous - 1] == '\t' || code[previous - 1] == '\r') {
		previous -= 1
	}
	return previous > 0 && code[previous - 1] == '\n'
}

@(private = "file")
is_closing :: proc(code: string, at: int) -> bool {
	for character in transmute([]byte)code[at:] {
		switch character {
		case ' ', '\t':
		case '}':
			return true
		case:
			return false
		}
	}
	return false
}

@(private = "file")
is_blank_line :: proc(code: string, at: int) -> bool {
	for character in transmute([]byte)code[at:] {
		switch character {
		case ' ', '\t', '\r':
		case '\n':
			return true
		case:
			return false
		}
	}
	return false
}
