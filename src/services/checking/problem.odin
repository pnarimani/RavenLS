package checking

import "../../lsp"
import "../../syntax"
import "base:intrinsics"
import "core:strings"
import "core:diff"

Problem :: struct {
	start, end: int,
	severity:   lsp.Diagnostic_Severity,
	is_syntax:  bool,
	message:    string,
	label:      string,
	tags:       []lsp.Diagnostic_Tag,
	related:    []Related,
	unchecked:  []string,
}

Related :: struct {
	path:         string,
	start, end:   int,
	message:      string,
	location:     lsp.Location,
	version:      syntax.File_Id,
	is_call_site: bool,
}

carry_over :: proc(problems: ^[dynamic]Problem, old_code, new_code: string) {
	if old_code == new_code {
		return
	}
	edits := edits_between(old_code, new_code)
	kept := 0
	for problem in problems {
		if start, end, is_untouched := move_range(edits, problem.start, problem.end); is_untouched {
			problems[kept] = problem
			problems[kept].start = start
			problems[kept].end = end
			kept += 1
		}
	}
	resize(problems, kept)
}

stretch_over :: proc(problems: ^[dynamic]Problem, old_code, new_code: string) {
	if old_code == new_code {
		return
	}
	edits := edits_between(old_code, new_code)
	kept := 0
	for problem in problems {
		first := edits_before(edits, problem.start, proc(edit: Edit_Span, start: int) -> bool {
			return edit.old_end <= start
		})
		last := max(first, edits_before(edits, problem.end, proc(edit: Edit_Span, end: int) -> bool {
			return edit.start < end
		}))
		if last > first && (edits[first].start <= problem.start || edits[last - 1].old_end >= problem.end) {
			continue
		}
		problems[kept] = problem
		problems[kept].start += shift_of(edits[:first])
		problems[kept].end += shift_of(edits[:last])
		kept += 1
	}
	resize(problems, kept)
}

@(private)
Edit_Span :: struct {
	start, old_end:  int,
	shift:           int,
	shift_before:    int,
	begins_with_gap: bool,
	ends_with_gap:   bool,
}

@(private)
edits_between :: proc(old_code, new_code: string) -> []Edit_Span {
	start, old_end, new_end := changed_part(old_code, new_code)
	edits := make([dynamic]Edit_Span, context.temp_allocator)
	is_one_place := start == old_end || start == new_end
	if is_one_place || strings.index_byte(old_code[start:old_end], '\n') < 0 && strings.index_byte(new_code[start:new_end], '\n') < 0 {
		add_edit(&edits, new_code, start, old_end, start, new_end)
		return edits[:]
	}
	compared, failed := diff.diff_text(old_code, new_code, context.temp_allocator, context.temp_allocator, .Line, {.Ignore_All_Space}, {flags = {.Compact}, max_cost = MAX_DIFF_COST})
	if failed != nil {
		add_edit(&edits, new_code, start, old_end, start, new_end)
		return edits[:]
	}
	old_at, new_at, old_from, new_from: int
	iterator := diff.edit_iterator_make(compared.changes)
	for run in diff.edit_iterate(&iterator) {
		if run.op != .Equal {
			old_at += lines_length(old_code[old_at:], run.a_hi - run.a_lo)
			new_at += lines_length(new_code[new_at:], run.b_hi - run.b_lo)
			continue
		}
		add_block(&edits, old_code, new_code, old_from, old_at, new_from, new_at)
		for _ in run.a_lo ..< run.a_hi {
			old_length, new_length := lines_length(old_code[old_at:], 1), lines_length(new_code[new_at:], 1)
			add_block(&edits, old_code, new_code, old_at, old_at + old_length, new_at, new_at + new_length)
			old_at += old_length
			new_at += new_length
		}
		old_from, new_from = old_at, new_at
	}
	add_block(&edits, old_code, new_code, old_from, old_at, new_from, new_at)
	return edits[:]
}

@(private = "file")
MAX_DIFF_COST :: 1024

@(private = "file")
lines_length :: proc(code: string, count: int) -> (length: int) {
	for _ in 0 ..< count {
		line_break := strings.index_byte(code[length:], '\n')
		if line_break < 0 {
			return len(code)
		}
		length += line_break + 1
	}
	return
}

@(private = "file")
add_block :: proc(edits: ^[dynamic]Edit_Span, old_code, new_code: string, old_from, old_to, new_from, new_to: int) {
	old_block, new_block := old_code[old_from:old_to], new_code[new_from:new_to]
	if old_block == new_block {
		return
	}
	start, old_end, new_end := changed_part(old_block, new_block)
	add_edit(edits, new_code, old_from + start, old_from + old_end, new_from + start, new_from + new_end)
}

@(private = "file")
changed_part :: proc(old_code, new_code: string) -> (start, old_end, new_end: int) {
	shorter := min(len(old_code), len(new_code))
	start = common_prefix(old_code, new_code, shorter)
	kept_at_end := common_suffix(old_code, new_code, shorter - start)
	return start, len(old_code) - kept_at_end, len(new_code) - kept_at_end
}

@(private = "file")
add_edit :: proc(edits: ^[dynamic]Edit_Span, new_code: string, start, old_end, new_start, new_end: int) {
	append(edits, Edit_Span {
		start = start,
		old_end = old_end,
		shift = (new_end - new_start) - (old_end - start),
		shift_before = shift_of(edits[:]),
		begins_with_gap = new_start == len(new_code) || is_space(new_code[new_start]),
		ends_with_gap = new_end == 0 || is_space(new_code[new_end - 1]),
	})
}

@(private = "file")
shift_of :: proc(edits: []Edit_Span) -> int {
	if len(edits) == 0 {
		return 0
	}
	last := edits[len(edits) - 1]
	return last.shift_before + last.shift
}

@(private = "file")
edits_before :: proc(edits: []Edit_Span, offset: int, is_before: proc(edit: Edit_Span, offset: int) -> bool) -> int {
	low, high := 0, len(edits)
	for low < high {
		middle := (low + high) / 2
		if is_before(edits[middle], offset) {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return low
}

@(private)
move_range :: proc(edits: []Edit_Span, start, end: int) -> (new_start, new_end: int, is_untouched: bool) {
	passed := edits_before(edits, start, proc(edit: Edit_Span, start: int) -> bool {
		return start > edit.old_end || start == edit.old_end && edit.ends_with_gap
	})
	if passed < len(edits) {
		next := edits[passed]
		if end > next.start || end == next.start && !next.begins_with_gap {
			return
		}
	}
	shift := shift_of(edits[:passed])
	return start + shift, end + shift, true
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
