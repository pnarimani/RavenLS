package integration_tests

import "../../src/arenas"
import "../../src/format"
import "../../src/syntax"
import "../../src/tasks"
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
no_style_changes_the_meaning_of_the_libraries :: proc(t: ^testing.T) {
	files := format_libraries(t, check_other_styles)
	defer delete(files)
	for file in files {
		testing.expectf(t, file.problem == "", "%s: %s", file.path, file.problem)
	}
}

@(test)
formatting_code_that_breaks_off_keeps_every_word :: proc(t: ^testing.T) {
	files := format_libraries(t, check_cut_file)
	defer delete(files)
	for file in files {
		testing.expectf(t, file.problem == "", "%s: %s", file.path, file.problem)
	}
}

@(test)
formatting_untidy_code_changes_no_meaning :: proc(t: ^testing.T) {
	files := format_libraries(t, check_untidy_file)
	defer delete(files)
	for file in files {
		testing.expectf(t, file.problem == "", "%s: %s", file.path, file.problem)
	}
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
	STYLES :: [?]format.Style {
		{tab_width = 4, max_blank_lines = 1, alignment = .Always, line_width = 100},
		{tab_width = 2, max_blank_lines = 0, alignment = .Never, indents_with_spaces = true, sorts_imports = true},
		{tab_width = 8, max_blank_lines = 9, line_width = 40, keeps_braces = true, keeps_semicolons = true, keeps_last_commas = true},
	}
	file := (^Library_File)(data)
	work: Work
	begin_work(&work, file.path)
	defer virtual.arena_destroy(&work.arena)
	context.allocator = virtual.arena_allocator(&work.arena)
	for style in STYLES {
		edits, ok := format_like_the_server(file, work.code, style)
		if !ok {
			file.problem = fmt.tprintf("the formatter refused its own result for %v", style)
			return
		}
		formatted := format.apply(work.code, edits)
		if !style.sorts_imports {
			file.problem = difference_between(work.code, formatted)
		} else if len(words_of(work.code)) != len(words_of(formatted)) {
			file.problem = "sorting imports lost a word"
		}
		if file.problem != "" {
			return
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
	file.problem = difference_between(work.code, format.apply(untidy, edits))
}

@(private = "file")
with_other_gaps :: proc(code: string) -> string {
	blanks := "\t   "
	result := strings.builder_make(0, len(code) * 2)
	state: tokenizer.Tokenizer
	tokenizer.init(&state, code, "", nil)
	random := u32(len(code))
	end := 0
	for {
		token := tokenizer.scan(&state)
		start := token.pos.offset if token.kind != .EOF else len(code)
		if start < end {
			continue
		}
		gap := code[end:start]
		if last_break := strings.last_index_byte(gap, '\n'); last_break >= 0 {
			strings.write_string(&result, gap[:last_break + 1])
			gap = gap[last_break + 1:]
		}
		if strings.trim(gap, " \t") != "" {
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
difference_between :: proc(old_code, new_code: string) -> string {
	old_words, new_words := words_of(old_code), words_of(new_code)
	for word, i in old_words {
		if i >= len(new_words) || new_words[i] != word {
			return fmt.aprintf("word %d is no longer %q", i, word, allocator = context.temp_allocator)
		}
	}
	if len(new_words) > len(old_words) {
		return "there are more words than before"
	}
	if tree_of(old_code) != tree_of(new_code) {
		return "the tree is different"
	}
	return ""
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
count_changes :: proc(file: ^Library_File, code: string, edits: []format.Edit) {
	line, counted_line, at := 0, -1, 0
	for edit in edits {
		line += strings.count(code[at:edit.start], "\n")
		at = edit.start
		if line != counted_line {
			file.changed_lines += 1
			counted_line = line
		}
		removed_lines := strings.count(code[edit.start:edit.end], "\n")
		file.changed_lines += max(removed_lines - 1, 0)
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
