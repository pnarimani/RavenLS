package parameters

import "../../refactor"
import "core:strings"

@(private)
Span :: [2]int

@(private)
List :: struct {
	code:        string,
	open, close: int,
	items:       []Span,
}

@(private = "file")
rest_of_line :: proc(code: string, offset: int) -> (next_line: int, is_free: bool) {
	rest := strings.trim_left(code[offset:], " \t,")
	at := len(code) - len(rest)
	if strings.has_prefix(rest, "//") {
		newline := strings.index_byte(rest, '\n')
		return len(code) if newline < 0 else at + newline + 1, true
	}
	if strings.has_prefix(rest, "\r\n") {
		return at + 2, true
	}
	if strings.has_prefix(rest, "\n") {
		return at + 1, true
	}
	return 0, false
}

@(private = "file")
starts_line :: proc(code: string, offset: int) -> (line_start: int, ok: bool) {
	line_start = strings.last_index_byte(code[:offset], '\n') + 1
	return line_start, strings.trim_left(code[line_start:offset], " \t") == ""
}

@(private = "file")
after_comma :: proc(code: string, offset: int) -> int {
	rest := strings.trim_left(code[offset:], " \t")
	if !strings.has_prefix(rest, ",") {
		return offset
	}
	return len(code) - len(strings.trim_left(rest[1:], " \t"))
}

@(private)
removal_of :: proc(list: List, first, last: int) -> (start, end: int) {
	code := list.code
	start, end = list.items[first][0], list.items[last][1]
	if line_start, is_first := starts_line(code, start); is_first && line_start > list.open {
		if next_line, is_last := rest_of_line(code, end); is_last && next_line <= list.close {
			return line_start, next_line
		}
	}
	if last + 1 < len(list.items) {
		next := list.items[last + 1][0]
		if strings.trim_left(code[end:next], " \t\r\n,") == "" {
			return start, next
		}
		return start, after_comma(code, end)
	}
	if first > 0 {
		previous := list.items[first - 1][1]
		if strings.contains(code[previous:start], "//") {
			return start, after_comma(code, end)
		}
		return previous, end
	}
	if strings.trim_space(code[list.open + 1:start]) == "" && strings.trim_left(code[end:list.close], " \t\r\n,") == "" {
		return list.open + 1, list.close
	}
	return start, after_comma(code, end)
}

@(private)
Insertion :: struct {
	at:             int,
	before, after:  string,
}

@(private)
insertion_of :: proc(list: List, at: int, newline: string) -> Insertion {
	code := list.code
	if len(list.items) == 0 {
		return {at = list.close}
	}
	if at < len(list.items) {
		start := list.items[at][0]
		if line_start, is_first := starts_line(code, start); is_first && line_start > list.open {
			return {line_start, refactor.indentation(code, line_start), strings.concatenate({",", newline})}
		}
		return {start, "", ", "}
	}
	last := list.items[len(list.items) - 1][1]
	rest := strings.trim_left(code[last:list.close], " \t")
	if strings.has_prefix(rest, ",") {
		comma := list.close - len(rest) + 1
		if next_line, is_free := rest_of_line(code, comma); is_free && next_line <= list.close {
			line_start := strings.last_index_byte(code[:list.items[len(list.items) - 1][0]], '\n') + 1
			return {next_line, refactor.indentation(code, line_start), strings.concatenate({",", newline})}
		}
		return {comma, " ", ""}
	}
	return {last, ", ", ""}
}
