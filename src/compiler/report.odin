package compiler

import "../lsp"
import "core:encoding/json"
import format "core:odin/tool-format"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

Code_Lookup :: struct {
	data: rawptr,
	find: proc(data: rawptr, path: string) -> (code: string, ok: bool),
}

@(private)
SYNTAX_PREFIX :: "Syntax Error: "

read_report :: proc(output: string, allocator := context.allocator) -> (report: format.Diagnostics, ok: bool) {
	if strings.trim_space(output) == "" {
		return {}, true
	}
	start := 0
	for !strings.has_prefix(output[start:], "{\n") && !strings.has_prefix(output[start:], "{\r\n") {
		line_end := strings.index_byte(output[start:], '\n')
		if line_end < 0 {
			return
		}
		start += line_end + 1
	}
	error := json.unmarshal_string(output[start:], &report, allocator = allocator)
	for &reported in report.errors {
		if reported.pos.file != "" {
			written := reported.pos.file
			reported.pos.file = native_path(written, allocator)
			delete(written, allocator)
		}
	}
	return report, error == nil
}

@(private = "file")
native_path :: proc(path: string, allocator := context.allocator) -> string {
	cleaned, _ := os.clean_path(path, allocator)
	return cleaned
}

problem_from :: proc(reported: format.Diagnostic, code: string, files: Code_Lookup, allocator := context.allocator) -> (problem: Problem) {
	problem.severity = .Warning if reported.type == "warning" else .Error
	problem.start, problem.end = range_of(reported.pos, code)
	if len(reported.msgs) == 0 {
		return
	}

	first := reported.msgs[0]
	problem.is_syntax = strings.has_prefix(first, SYNTAX_PREFIX)
	for prefix in ([]string{SYNTAX_PREFIX, "Error: ", "Warning: "}) {
		first = strings.trim_prefix(first, prefix)
	}
	problem.tags = tags_of(first, allocator)

	message := strings.builder_make(allocator)
	strings.write_string(&message, strings.trim_right_space(first))
	related := make([dynamic]Related, allocator)
	previous: string
	for line in reported.msgs[1:] {
		if line == previous || strings.trim_space(line) == "" {
			continue
		}
		previous = line
		shown := line
		if other, is_known := related_place(line, files); is_known {
			description := strings.trim_space(other.message)
			shown = "" if description == "" else strings.trim_right_space(other.message)
			other.message = strings.clone(description if description != "" else "here", allocator)
			other.path = strings.clone(other.path, allocator)
			append(&related, other)
		}
		if shown != "" {
			strings.write_byte(&message, '\n')
			strings.write_string(&message, strings.trim_right_space(shown))
		}
	}
	problem.message = strings.to_string(message)
	problem.related = related[:]
	return
}

range_at :: proc(code: string, offset: int) -> (start, end: int) {
	start = clamp(offset, 0, len(code))
	if start == len(code) || is_space(code[start]) {
		before := strings.trim_right_space(code[:start])
		if before == "" {
			return start, start
		}
		_, width := utf8.decode_last_rune_in_string(before)
		return len(before) - width, len(before)
	}
	line := code[start:]
	if line_end := strings.index_any(line, "\r\n"); line_end >= 0 {
		line = line[:line_end]
	}
	switch line[0] {
	case '"', '`', '\'':
		return start, start + quoted_length(line)
	}
	word := word_length(line)
	if word == 0 {
		_, width := utf8.decode_rune_in_string(line)
		return start, start + width
	}
	if line[:word] == "import" {
		if quote := strings.index_any(line, "\"`"); quote >= 0 {
			return start, start + quote + quoted_length(line[quote:])
		}
	}
	return start, start + word
}

package_conflicts :: proc(report: format.Diagnostics, allocator := context.allocator) -> []string {
	paths := make([dynamic]string, allocator)
	for reported in report.errors {
		if reported.pos.file == "" || len(reported.msgs) == 0 {
			continue
		}
		message := reported.msgs[0]
		if strings.has_prefix(message, "Redeclaration of 'main'") || strings.contains(message, "Different package name") {
			append(&paths, reported.pos.file)
		}
	}
	return paths[:]
}

@(private = "file")
range_of :: proc(position: format.Diagnostic_Pos, code: string) -> (start, end: int) {
	width := position.end_column - position.column
	if width <= 0 {
		return range_at(code, position.offset)
	}
	start = clamp(position.offset, 0, len(code))
	end = start
	for _ in 0 ..< width {
		if end == len(code) || code[end] == '\n' {
			break
		}
		_, size := utf8.decode_rune_in_string(code[end:])
		end += size
	}
	if width == 1 && end > start && !ends_with_word(code[:start]) {
		end = start + max(word_length(code[start:]), end - start)
	}
	return
}

@(private = "file")
ends_with_word :: proc(code: string) -> bool {
	_, width := utf8.decode_last_rune_in_string(code)
	return width > 0 && word_length(code[len(code) - width:]) > 0
}

@(private = "file")
related_place :: proc(line: string, files: Code_Lookup) -> (related: Related, ok: bool) {
	location, description, is_call_site := split_place(line) or_return
	bracket := strings.last_index_byte(location, '(')
	if bracket < 0 || !strings.has_suffix(location, ")") {
		return
	}
	line_text, _, column_text := strings.partition(location[bracket + 1:len(location) - 1], ":")
	line_number, has_line := strconv.parse_int(line_text, 10)
	column, has_column := strconv.parse_int(column_text, 10)
	if !has_line || !has_column {
		return
	}
	related.path = native_path(location[:bracket], context.temp_allocator)
	code := files.find(files.data, related.path) or_return
	related.message = description
	related.is_call_site = is_call_site
	related.start, related.end = range_at(code, offset_of(code, line_number, column))
	return related, true
}

@(private = "file")
split_place :: proc(line: string) -> (location, description: string, is_call_site, ok: bool) {
	if at := strings.index(line, ") instantiated as "); at >= 0 {
		return strings.trim_space(line[:at + 1]), strings.trim_space(line[at + 1:]), true, true
	}
	trimmed := strings.trim_right_space(line)
	at := strings.index(trimmed, "at /") if ODIN_OS != .Windows else strings.index(trimmed, "at ")
	if at < 0 || at > 0 && !is_space(trimmed[at - 1]) {
		return
	}
	return trimmed[at + len("at "):], trimmed[:at], false, true
}

@(private = "file")
offset_of :: proc(code: string, line, column: int) -> (offset: int) {
	for _ in 1 ..< line {
		line_end := strings.index_byte(code[offset:], '\n')
		if line_end < 0 {
			return len(code)
		}
		offset += line_end + 1
	}
	for _ in 1 ..< column {
		if offset == len(code) || code[offset] == '\n' {
			break
		}
		_, size := utf8.decode_rune_in_string(code[offset:])
		offset += size
	}
	return
}

@(private = "file")
tags_of :: proc(message: string, allocator := context.allocator) -> []lsp.Diagnostic_Tag {
	switch {
	case strings.contains(message, "declared but not used"):
		return slice.clone([]lsp.Diagnostic_Tag{.Unnecessary}, allocator)
	case strings.contains(message, " is deprecated"):
		return slice.clone([]lsp.Diagnostic_Tag{.Deprecated}, allocator)
	}
	return nil
}

@(private)
quoted_length :: proc(line: string) -> int {
	for i := 1; i < len(line); i += 1 {
		if line[i] == '\\' && line[0] != '`' {
			i += 1
		} else if line[i] == line[0] {
			return i + 1
		}
	}
	return len(line)
}

@(private)
word_length :: proc(line: string) -> int {
	for character, i in line {
		switch character {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', 0x80 ..= utf8.MAX_RUNE:
		case:
			return i
		}
	}
	return len(line)
}

is_space :: proc(character: byte) -> bool {
	return character == ' ' || character == '\t' || character == '\n' || character == '\r'
}
