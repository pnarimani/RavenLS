package checking

import "../../lsp"
import "base:intrinsics"

Problem :: struct {
	start, end: int,
	severity:   lsp.Diagnostic_Severity,
	is_syntax:  bool,
	message:    string,
	tags:       []lsp.Diagnostic_Tag,
	related:    []Related,
}

Related :: struct {
	path:       string,
	start, end: int,
	message:    string,
}

carry_over :: proc(problems: ^[dynamic]Problem, old_code, new_code: string) {
	if old_code == new_code {
		return
	}
	edit := edit_between(old_code, new_code)
	kept := 0
	for problem in problems {
		if start, end, is_untouched := move_range(edit, problem.start, problem.end); is_untouched {
			problems[kept] = problem
			problems[kept].start = start
			problems[kept].end = end
			kept += 1
		}
	}
	resize(problems, kept)
}

@(private)
Edit_Span :: struct {
	start, old_end: int,
	shift:          int,
}

@(private)
edit_between :: proc(old_code, new_code: string) -> Edit_Span {
	shorter := min(len(old_code), len(new_code))
	start := common_prefix(old_code, new_code, shorter)
	kept_at_end := common_suffix(old_code, new_code, shorter - start)
	return {start, len(old_code) - kept_at_end, len(new_code) - len(old_code)}
}

@(private)
move_range :: proc(edit: Edit_Span, start, end: int) -> (new_start, new_end: int, is_untouched: bool) {
	if end < edit.start {
		return start, end, true
	}
	if start > edit.old_end {
		return start + edit.shift, end + edit.shift, true
	}
	return
}

@(private = "file")
WORD_SIZE :: size_of(u64)

@(private = "file")
common_prefix :: proc(a, b: string, limit: int) -> (length: int) {
	for length + WORD_SIZE <= limit && word_at(a, length) == word_at(b, length) {
		length += WORD_SIZE
	}
	for length < limit && a[length] == b[length] {
		length += 1
	}
	return
}

@(private = "file")
common_suffix :: proc(a, b: string, limit: int) -> (length: int) {
	for length + WORD_SIZE <= limit && word_at(a, len(a) - length - WORD_SIZE) == word_at(b, len(b) - length - WORD_SIZE) {
		length += WORD_SIZE
	}
	for length < limit && a[len(a) - length - 1] == b[len(b) - length - 1] {
		length += 1
	}
	return
}

@(private = "file")
word_at :: proc(code: string, offset: int) -> u64 {
	return intrinsics.unaligned_load((^u64)(raw_data(code[offset:])))
}
