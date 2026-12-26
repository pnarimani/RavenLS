package integration_tests

import "../../src/arenas"
import "../../src/format"
import "../../src/syntax"
import "../../src/tasks"
import "base:runtime"
import "core:fmt"
import "core:hash"
import "core:mem/virtual"
import "core:odin/ast"
import "core:odin/parser"
import "core:odin/tokenizer"
import "core:os"
import "core:reflect"
import "core:slice"
import "core:strings"
import "core:testing"

LIBRARY_STEP :: #config(LIBRARY_STEP, 16)

@(private = "file")
STYLES := [?]format.Style {
	{indents_with_spaces = true, tab_width = 4, max_blank_lines = 2},
	{indents_with_spaces = true, tab_width = 2, max_blank_lines = 2},
	{indents_with_spaces = true, tab_width = 8, max_blank_lines = 2},
	{tab_width = 1, max_blank_lines = 2},
	{tab_width = 8, max_blank_lines = 2},
	{tab_width = 4, max_blank_lines = 0},
	{tab_width = 4, max_blank_lines = 1},
	{tab_width = 4, max_blank_lines = 2, line_width = 100},
	{tab_width = 4, max_blank_lines = 2, line_width = 40},
	{tab_width = 4, max_blank_lines = 2, line_width = 20},
	{tab_width = 4, max_blank_lines = 2, sorts_imports = true},
	{tab_width = 4, max_blank_lines = 2, alignment = .Always},
	{tab_width = 4, max_blank_lines = 2, alignment = .Never},
	{tab_width = 4, max_blank_lines = 2, keeps_braces = true},
	{tab_width = 4, max_blank_lines = 2, keeps_semicolons = true},
	{tab_width = 4, max_blank_lines = 2, keeps_last_commas = true},
	{indents_with_spaces = true, tab_width = 2, max_blank_lines = 1, alignment = .Always, line_width = 100, sorts_imports = true},
	{tab_width = 8, max_blank_lines = 0, alignment = .Never, line_width = 40, keeps_braces = true, keeps_semicolons = true, keeps_last_commas = true},
	{tab_width = 4, max_blank_lines = 2, blank_lines_after_control_flow = 1},
	{tab_width = 4, max_blank_lines = 2, blank_lines_after_control_flow = 2, keeps_braces = true, keeps_semicolons = true},
	{tab_width = 4, max_blank_lines = 2, blank_lines_after_control_flow = 1, alignment = .Always, line_width = 40, sorts_imports = true},
}

@(private = "file")
Reason :: enum {
	Blank_At_Line_End,
	End_Of_File,
	Blank_Lines,
	Indentation,
	Braces_And_Else,
	Semicolon,
	Last_Comma,
	Columns,
	Space_Inside_Braces,
	Other_Space,
}

@(private = "file")
Library_File :: struct {
	path:          string,
	pool:          ^arenas.Pool,
	problem:       string,
	line_count:    int,
	changed_lines: int,
	reasons:       [Reason]int,
	style_lines:   [len(STYLES)]int,
}

@(test)
formatting_the_libraries_changes_no_meaning_and_settles_at_once :: proc(t: ^testing.T) {
	files := format_libraries(t, check_library_file)
	defer delete(files)

	line_count, changed_files, changed_lines: int
	reasons: [Reason]int
	for file in files {
		testing.expectf(t, file.problem == "", "%s: %s", file.path, file.problem)
		line_count += file.line_count
		changed_files += int(file.changed_lines > 0)
		changed_lines += file.changed_lines
		for count, reason in file.reasons {
			reasons[reason] += count
		}
	}
	testing.expectf(t, len(files) * LIBRARY_STEP > 2_000, "only %d files were formatted", len(files))
	testing.expectf(t, changed_lines * 30 < line_count, "%d of %d lines change, which is more than the style of the libraries explains", changed_lines, line_count)
	when LIBRARY_STEP == 1 {
		fmt.printfln("%d of %d files and %d of %d lines change", changed_files, len(files), changed_lines, line_count)
		for count, reason in reasons {
			fmt.printfln("%8d edits: %v", count, reason)
		}
	}
}

@(test)
every_style_keeps_the_meaning_of_the_libraries_and_settles_at_once :: proc(t: ^testing.T) {
	files := format_libraries(t, check_other_styles)
	defer delete(files)
	expect_no_problems(t, files)
	when LIBRARY_STEP == 1 {
		for style, i in STYLES {
			changed_files, changed_lines: int
			for file in files {
				changed_files += int(file.style_lines[i] > 0)
				changed_lines += file.style_lines[i]
			}
			fmt.printfln("%5d files and %7d lines change with %v", changed_files, changed_lines, style)
		}
	}
}

@(test)
every_shape_of_a_library_file_survives_formatting :: proc(t: ^testing.T) {
	files := format_libraries(t, check_shapes)
	defer delete(files)
	expect_no_problems(t, files)
}

@(test)
formatting_code_that_breaks_off_keeps_every_word :: proc(t: ^testing.T) {
	files := format_libraries(t, check_cut_file)
	defer delete(files)
	expect_no_problems(t, files)
}

@(test)
formatting_untidy_code_changes_no_meaning :: proc(t: ^testing.T) {
	files := format_libraries(t, check_untidy_file)
	defer delete(files)
	expect_no_problems(t, files)
}

@(private = "file")
expect_no_problems :: proc(t: ^testing.T, files: []Library_File, loc := #caller_location) {
	failed := 0
	for file in files {
		if file.problem != "" {
			failed += 1
			if failed <= 20 {
				testing.expectf(t, false, "%s: %s", file.path, file.problem, loc = loc)
			}
		}
	}
	testing.expectf(t, failed == 0, "%d of %d files have a problem", failed, len(files), loc = loc)
}

@(private = "file")
format_libraries :: proc(t: ^testing.T, check: proc(data: rawptr)) -> []Library_File {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)

	paths := make([dynamic]string, context.temp_allocator)
	for collection in ([]string{"base", "core", "vendor"}) {
		walker := os.walker_create(strings.concatenate({ODIN_ROOT, "/", collection}, context.temp_allocator))
		defer os.walker_destroy(&walker)
		for info in os.walker_walk(&walker) {
			if strings.has_suffix(info.name, ".odin") {
				append(&paths, strings.clone(info.fullpath, context.temp_allocator))
			}
		}
	}
	slice.sort(paths[:])

	files := make([]Library_File, (len(paths) + LIBRARY_STEP - 1) / LIBRARY_STEP)
	workers: tasks.Pool
	tasks.start(&workers, 8)
	for &file, i in files {
		file.path = paths[i * LIBRARY_STEP]
		file.pool = &pool
		tasks.submit(&workers, .Interactive, check, &file)
	}
	tasks.stop(&workers)
	return files
}

@(private = "file")
Work :: struct {
	arena: virtual.Arena,
	code:  string,
}

@(private = "file")
begin_work :: proc(work: ^Work, path: string) {
	context.allocator = virtual.arena_allocator(&work.arena)
	content, _ := os.read_entire_file(path, context.allocator)
	work.code = string(content)
}

@(private = "file")
format_like_the_server :: proc(file: ^Library_File, code: string, style := format.DEFAULT_STYLE) -> (edits: []format.Edit, ok: bool) {
	source := syntax.create(file.pool, file.path, 0, code)
	defer syntax.release(source)
	offsets := make([dynamic]int)
	for error in syntax.errors(source) {
		append(&offsets, error.offset)
	}
	return format.edits_of(code, style, {tree = syntax.tree(source), error_offsets = offsets[:]})
}

@(private = "file")
check_library_file :: proc(data: rawptr) {
	file := (^Library_File)(data)
	work: Work
	begin_work(&work, file.path)
	defer virtual.arena_destroy(&work.arena)
	context.allocator = virtual.arena_allocator(&work.arena)

	edits, ok := format_like_the_server(file, work.code)
	if !ok {
		file.problem = "the formatter refused its own result"
		return
	}
	formatted := format.apply(work.code, edits)
	if file.problem = difference_between(work.code, formatted); file.problem != "" {
		return
	}
	if again, _ := format_like_the_server(file, formatted); len(again) > 0 {
		file.problem = "formatting twice changes the code again"
		return
	}
	file.line_count = strings.count(work.code, "\n")
	count_changes(file, work.code, edits)
}

@(private = "file")
check_other_styles :: proc(data: rawptr) {
	file := (^Library_File)(data)
	work: Work
	begin_work(&work, file.path)
	defer virtual.arena_destroy(&work.arena)
	scratch: virtual.Arena
	defer virtual.arena_destroy(&scratch)
	context.allocator = virtual.arena_allocator(&scratch)
	for style, i in STYLES {
		defer virtual.arena_free_all(&scratch)
		edits, ok := format_like_the_server(file, work.code, style)
		if !ok {
			report_problem(file, "the formatter refused its own result for %v", style)
			return
		}
		formatted := format.apply(work.code, edits)
		if problem := difference_between(work.code, formatted, style.sorts_imports); problem != "" {
			report_problem(file, "%s with %v", problem, style)
			return
		}
		if again, _ := format_like_the_server(file, formatted, style); len(again) > 0 {
			report_problem(file, "formatting twice changes line %d again with %v", strings.count(formatted[:again[0].start], "\n") + 1, style)
			return
		}
		file.style_lines[i] = changed_lines_of(work.code, edits)
	}
}

@(private = "file")
report_problem :: proc(file: ^Library_File, format_string: string, arguments: ..any) {
	message := fmt.tprintf(format_string, ..arguments)
	file.problem = strings.clone(message, runtime.heap_allocator())
}

@(private = "file")
formatted_like_the_server :: proc(file: ^Library_File, code: string) -> string {
	edits, ok := format_like_the_server(file, code)
	if !ok {
		report_problem(file, "the formatter refused its own result")
	}
	return format.apply(code, edits)
}

@(private = "file")
check_shapes :: proc(data: rawptr) {
	file := (^Library_File)(data)
	work: Work
	begin_work(&work, file.path)
	defer virtual.arena_destroy(&work.arena)
	context.allocator = virtual.arena_allocator(&work.arena)

	code, _ := strings.replace_all(work.code, "\r\n", "\n")
	formatted := formatted_like_the_server(file, code)

	with_returns, _ := strings.replace_all(code, "\n", "\r\n")
	expected_returns, _ := strings.replace_all(formatted, "\n", "\r\n")
	if formatted_like_the_server(file, with_returns) != expected_returns {
		report_problem(file, "carriage returns change the result")
	}
	if formatted_like_the_server(file, strings.concatenate({BYTE_ORDER_MARK, code})) != strings.concatenate({BYTE_ORDER_MARK, formatted}) {
		report_problem(file, "a byte order mark changes the result")
	}
	if formatted_like_the_server(file, strings.trim_right(code, "\n")) != formatted {
		report_problem(file, "a missing line break at the end changes the result")
	}

	untidy := with_other_gaps(code, true)
	check_region_turned_off(file, untidy)
	check_broken_declaration(file, untidy)
	check_missing_brace(file, untidy)
	check_selections(file, untidy)
	check_typing(file, untidy)
}

@(private = "file")
BYTE_ORDER_MARK :: "\ufeff"

@(private = "file")
check_formatted_and_settled :: proc(file: ^Library_File, code, what: string) -> (formatted: string) {
	formatted = formatted_like_the_server(file, code)
	if problem := difference_between(code, formatted); problem != "" {
		report_problem(file, "%s: %s", what, problem)
	} else if again, _ := format_like_the_server(file, formatted); len(again) > 0 {
		report_problem(file, "%s: formatting twice changes line %d again", what, strings.count(formatted[:again[0].start], "\n") + 1)
	}
	return
}

@(private = "file")
free_line_starts :: proc(code: string) -> []int {
	starts := make([dynamic]int)
	state: tokenizer.Tokenizer
	tokenizer.init(&state, code, "", nil)
	end := 0
	for {
		token := tokenizer.scan(&state)
		start := token.pos.offset if token.kind != .EOF else len(code)
		if start < end {
			continue
		}
		for i in end ..< start {
			if code[i] == '\n' && (i == 0 || code[i - 1] != '\\') {
				append(&starts, i + 1)
			}
		}
		if token.kind == .EOF {
			return starts[:]
		}
		end = start + len(token.text)
	}
}

@(private = "file")
with_region_turned_off :: proc(code: string, first_line, last_line: int) -> (marked, region: string) {
	starts := free_line_starts(code)
	first, last := starts[first_line], starts[last_line]
	return strings.concatenate({code[:first], "// ravenls: format off\n", code[first:last], "// ravenls: format on\n", code[last:]}), code[first:last]
}

@(private = "file")
check_region_turned_off :: proc(file: ^Library_File, code: string) {
	lines := len(free_line_starts(code))
	if lines < 8 {
		return
	}
	marked, region := with_region_turned_off(code, lines / 3, lines * 2 / 3)
	formatted := check_formatted_and_settled(file, marked, "a region that is turned off")
	if !strings.contains(formatted, region) {
		report_problem(file, "a region that is turned off was changed")
	}
}

@(private = "file")
check_broken_declaration :: proc(file: ^Library_File, code: string) {
	HEADER_END :: "{\n"
	at, found := 0, -1
	for found < 0 {
		declaration := strings.index(code[at:], ":: proc")
		if declaration < 0 {
			return
		}
		at += declaration + 2
		line_end := strings.index_byte(code[at:], '\n') + at
		if line_end > at && strings.has_suffix(code[:line_end + 1], HEADER_END) && at > len(code) / 3 {
			found = line_end + 1
		}
	}
	close := strings.index(code[found - 1:], "\n}\n")
	line_start := strings.last_index_byte(code[:found - 1], '\n') + 1
	_, is_outside_literals := slice.binary_search(free_line_starts(code), line_start)
	if close < 0 || !is_outside_literals || code[line_start] == ' ' || code[line_start] == '\t' {
		return
	}
	broken := strings.concatenate({code[:found], "\tbroken  :=  1  2\n", code[found:]})
	declaration_end := found - 1 + close + len("\n}\n") + len("\tbroken  :=  1  2\n")
	formatted := formatted_like_the_server(file, broken)
	if !slice.equal(words_of(broken), words_of(formatted)) {
		report_problem(file, "a word was lost or changed beside a syntax error")
	}
	if !strings.contains(formatted, broken[line_start:declaration_end]) {
		report_problem(file, "a declaration with a syntax error was changed")
	}
	if again, _ := format_like_the_server(file, formatted); len(again) > 0 {
		report_problem(file, "beside a syntax error, formatting twice changes line %d again", strings.count(formatted[:again[0].start], "\n") + 1)
	}
}

@(private = "file")
check_missing_brace :: proc(file: ^Library_File, code: string) {
	middle := len(code) / 2
	brace := strings.index_byte(code[middle:], '}')
	if brace < 0 {
		return
	}
	broken := strings.concatenate({code[:middle + brace], code[middle + brace + 1:]})
	formatted := formatted_like_the_server(file, broken)
	if !slice.equal(words_of(broken), words_of(formatted)) {
		report_problem(file, "a word was lost or changed where a brace is missing")
	}
}

@(private = "file")
check_selections :: proc(file: ^Library_File, code: string) {
	starts := free_line_starts(code)
	if len(starts) < 8 {
		return
	}
	for part in 1 ..= 5 {
		first := starts[len(starts) * part / 7]
		last := starts[min(len(starts) * part / 7 + part * 3, len(starts) - 1)]
		if last <= first {
			continue
		}
		edits, ok := format.edits_in(code, {first, last}, format.DEFAULT_STYLE)
		formatted := format.apply(code, edits)
		if !ok {
			report_problem(file, "the formatter refused its own result for a selection")
		} else if problem := difference_between(code, formatted); problem != "" {
			report_problem(file, "a selection: %s", problem)
		}
		for edit in edits {
			if edit.start < first - 1 || edit.end > last {
				report_problem(file, "formatting a selection changes line %d outside of it", strings.count(code[:edit.start], "\n") + 1)
			}
		}
	}
}

@(private = "file")
check_typing :: proc(file: ^Library_File, code: string) {
	starts := free_line_starts(code)
	if len(starts) < 8 {
		return
	}
	for part in 1 ..= 5 {
		offset := starts[len(starts) * part / 7]
		typed := format.edits_after_typing(code, '\n', offset)
		if problem := difference_between(code, format.apply(code, typed)); problem != "" {
			report_problem(file, "after a line break: %s", problem)
		}
		brace := strings.index_byte(code[offset:], '}')
		if brace >= 0 {
			typed = format.edits_after_typing(code, '}', offset + brace + 1)
			if problem := difference_between(code, format.apply(code, typed)); problem != "" {
				report_problem(file, "after a closing brace: %s", problem)
			}
		}
	}
}

@(private = "file")
check_cut_file :: proc(data: rawptr) {
	file := (^Library_File)(data)
	work: Work
	begin_work(&work, file.path)
	defer virtual.arena_destroy(&work.arena)
	context.allocator = virtual.arena_allocator(&work.arena)
	for part in 1 ..= 3 {
		cut := work.code[:len(work.code) * part / 4]
		edits, _ := format_like_the_server(file, cut)
		formatted := format.apply(cut, edits)
		if !slice.equal(words_of(cut), words_of(formatted)) {
			file.problem = "a word was lost or changed in unfinished code"
			return
		}
		position := len(cut) - 1
		typed := format.edits_after_typing(cut, '\n', position)
		if !slice.equal(words_of(cut), words_of(format.apply(cut, typed))) {
			file.problem = "a word was lost or changed while typing"
			return
		}
	}
}

@(private = "file")
check_untidy_file :: proc(data: rawptr) {
	file := (^Library_File)(data)
	work: Work
	begin_work(&work, file.path)
	defer virtual.arena_destroy(&work.arena)
	context.allocator = virtual.arena_allocator(&work.arena)
	untidy := with_other_gaps(work.code)
	edits, ok := format_like_the_server(file, untidy)
	if !ok {
		file.problem = "the formatter refused its own result for untidy code"
		return
	}
	formatted := format.apply(untidy, edits)
	file.problem = difference_between(work.code, formatted)
	if file.problem == "" {
		if again, _ := format_like_the_server(file, formatted); len(again) > 0 {
			report_problem(file, "formatting untidy code twice changes line %d again", strings.count(formatted[:again[0].start], "\n") + 1)
		}
	}
}

@(private = "file")
with_other_gaps :: proc(code: string, keeps_indentation := false) -> string {
	blanks := "\t   "
	result := strings.builder_make(0, len(code) * 2)
	state: tokenizer.Tokenizer
	tokenizer.init(&state, code, "", nil)
	random := u32(len(code) - strings.count(code, "\r"))
	end := 0
	for {
		token := tokenizer.scan(&state)
		start := token.pos.offset if token.kind != .EOF else len(code)
		if start < end {
			continue
		}
		gap := code[end:start]
		last_break := strings.last_index_byte(gap, '\n')
		if last_break >= 0 {
			strings.write_string(&result, gap[:last_break + 1])
			gap = gap[last_break + 1:]
		}
		is_kept_indentation := keeps_indentation && last_break >= 0
		if is_kept_indentation || strings.trim(gap, " \t") != "" {
			strings.write_string(&result, gap)
		} else if gap != "" {
			random = random * 1_664_525 + 1_013_904_223
			strings.write_string(&result, blanks[random >> 30:])
		}
		if token.kind == .EOF {
			return strings.to_string(result)
		}
		strings.write_string(&result, token.text)
		end = start + len(token.text)
	}
}

@(private = "file")
difference_between :: proc(old_code, new_code: string, may_reorder := false) -> string {
	old_words, new_words := words_of(old_code), words_of(new_code)
	if may_reorder {
		slice.sort(old_words)
		slice.sort(new_words)
	}
	for word, i in old_words {
		if i >= len(new_words) || new_words[i] != word {
			return fmt.aprintf("word %d is no longer %q", i, word, allocator = context.temp_allocator)
		}
	}
	if len(new_words) > len(old_words) {
		return "there are more words than before"
	}
	if tree_of(without_indentation(old_code)) != tree_of(without_indentation(new_code)) {
		return "the tree is different"
	}
	return ""
}

@(private = "file")
without_indentation :: proc(code: string) -> string {
	result := strings.builder_make(0, len(code))
	rest := code
	for line in strings.split_lines_after_iterator(&rest) {
		strings.write_string(&result, strings.trim_left(line, " \t"))
	}
	return strings.to_string(result)
}

@(private = "file")
words_of :: proc(code: string) -> []string {
	words := make([dynamic]string)
	state: tokenizer.Tokenizer
	tokenizer.init(&state, code, "", nil)
	for {
		token := tokenizer.scan(&state)
		#partial switch token.kind {
		case .EOF:
			return words[:]
		case .Semicolon:
			continue
		case .Close_Brace, .Close_Paren, .Close_Bracket:
			last_code := len(words) - 1
			for last_code >= 0 && (strings.has_prefix(words[last_code], "//") || strings.has_prefix(words[last_code], "/*")) {
				last_code -= 1
			}
			if last_code >= 0 && words[last_code] == "," {
				ordered_remove(&words, last_code)
			}
		}
		append(&words, strings.trim_right(token.text, "\r"))
	}
}

@(private = "file")
Tree :: struct {
	hash:                    u64,
	node_count, error_count: int,
}

@(private = "file")
tree_of :: proc(code: string) -> (result: Tree) {
	file := ast.File {
		src = code,
	}
	state := parser.default_parser()
	state.err = nil
	state.warn = nil
	parser.parse_file(&state, &file)
	visitor := ast.Visitor {
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			result := (^Tree)(visitor.data)
			if node == nil {
				result.hash = hash.fnv64a({0}, result.hash)
				return nil
			}
			name: string
			#partial switch typed in node.derived {
			case ^ast.Comment_Group:
				return nil
			case ^ast.Ident:
				name = typed.name
			case ^ast.Basic_Lit:
				name = typed.tok.text
			case ^ast.Binary_Expr:
				name = typed.op.text
			}
			tag := i64(reflect.get_union_variant_raw_tag(node.derived))
			result.hash = hash.fnv64a(reflect.as_bytes(tag), result.hash)
			result.hash = hash.fnv64a(transmute([]byte)name, result.hash)
			result.node_count += 1
			return visitor
		},
		data  = &result,
	}
	for declaration in file.decls {
		ast.walk(&visitor, declaration)
	}
	result.error_count = state.error_count
	return
}

@(private = "file")
changed_lines_of :: proc(code: string, edits: []format.Edit) -> (changed: int) {
	line, counted_line, at := 0, -1, 0
	for edit in edits {
		line += strings.count(code[at:edit.start], "\n")
		at = edit.start
		if line != counted_line {
			changed += 1
			counted_line = line
		}
		removed_lines := strings.count(code[edit.start:edit.end], "\n")
		changed += max(removed_lines - 1, 0)
	}
	return
}

@(private = "file")
count_changes :: proc(file: ^Library_File, code: string, edits: []format.Edit) {
	file.changed_lines = changed_lines_of(code, edits)
	for edit in edits {
		file.reasons[reason_for(code, edit)] += 1
	}
}

@(private = "file")
reason_for :: proc(code: string, edit: format.Edit) -> Reason {
	old := code[edit.start:edit.end]
	before, after := code[:edit.start], code[edit.end:]
	switch {
	case strings.contains(old, ";"):
		return .Semicolon
	case strings.contains(edit.new_text, ","):
		return .Last_Comma
	case strings.trim_space(after) == "":
		return .End_Of_File
	case strings.contains(old, "\n"):
		is_joined := !strings.contains(edit.new_text, "\n") && !strings.has_suffix(before, "\n") && !strings.has_prefix(after, "\n")
		return .Braces_And_Else if is_joined else .Blank_Lines
	case strings.has_prefix(after, "\n") || strings.has_prefix(after, "\r"):
		return .Blank_At_Line_End
	case strings.trim_space(before[strings.last_index_byte(before, '\n') + 1:]) == "":
		return .Indentation
	case len(old) > 1 || len(edit.new_text) > 1 || strings.has_suffix(before, " ") || strings.has_prefix(after, " "):
		return .Columns
	case strings.has_suffix(before, "{") || strings.has_prefix(after, "}"):
		return .Space_Inside_Braces
	}
	return .Other_Space
}
