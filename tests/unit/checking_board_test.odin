package unit_tests

import "../../src/arenas"
import "../../src/lsp"
import "../../src/service"
import "../../src/compiler"
import "../../src/services/checking"
import "../../src/syntax"
import "../../src/text"
import "../testkit"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
Board_Trial :: struct {
	t:         ^testing.T,
	client:    lsp.Client,
	files:     arenas.Pool,
	current:   map[string]^syntax.File,
	board:     checking.Board,
	published: [dynamic]string,
	last:      lsp.Publish_Diagnostics_Params,
}

@(private = "file")
begin_board :: proc(trial: ^Board_Trial, t: ^testing.T) {
	trial.t = t
	trial.client.capabilities.text_document.publish_diagnostics.related_information = true
	trial.client.capabilities.text_document.publish_diagnostics.tag_support.value_set = slice.clone([]lsp.Diagnostic_Tag{.Unnecessary, .Deprecated}, context.temp_allocator)
	trial.current = make(map[string]^syntax.File, context.temp_allocator)
	trial.published = make([dynamic]string, context.temp_allocator)
	arenas.init(&trial.files, syntax.ARENA_LIMITS)
	checking.init_board(&trial.board, &trial.client, trial, proc(data: rawptr, params: lsp.Publish_Diagnostics_Params) {
		trial := (^Board_Trial)(data)
		context.allocator = context.temp_allocator
		path := strings.trim_prefix(params.uri, "file://")
		shown := strings.builder_make()
		version, has_version := params.version.?
		if has_version {
			fmt.sbprintf(&shown, "%s version %d: ", path, version)
		} else {
			fmt.sbprintf(&shown, "%s: ", path)
		}
		file := trial.current[path]
		ranges := make([dynamic]testkit.Marked_Range)
		for diagnostic in params.diagnostics {
			message, _, _ := strings.partition(diagnostic.message, "\n")
			start := text.offset_at(file.text, file.lines, diagnostic.range.start, trial.client.encoding)
			end := text.offset_at(file.text, file.lines, diagnostic.range.end, trial.client.encoding)
			append(&ranges, testkit.Marked_Range{SEVERITY_LABELS[diagnostic.severity.?], message, start, end})
		}
		strings.write_string(&shown, testkit.render_markers({text = file.text, ranges = ranges[:]}))
		append(&trial.published, strings.to_string(shown))
		if os.base(path) == "main.odin" {
			trial.last = params
			trial.last.diagnostics = slice.clone(params.diagnostics)
		}
	})
}

@(private = "file")
end_board :: proc(trial: ^Board_Trial) {
	checking.destroy_board(&trial.board)
	for _, file in trial.current {
		syntax.release(file)
	}
	testing.expect_value(trial.t, arenas.live_count(&trial.files), 0)
	arenas.destroy(&trial.files)
}

@(private = "file")
expect_published :: proc(trial: ^Board_Trial, expected: ..string, loc := #caller_location) {
	testing.expect_value(trial.t, strings.join(trial.published[:], "\n", context.temp_allocator), strings.join(expected, "\n", context.temp_allocator), loc = loc)
	clear(&trial.published)
}

@(private = "file")
hold :: proc(trial: ^Board_Trial, path, code: string, version := 0) -> ^syntax.File {
	file := syntax.create(&trial.files, path, version, code, strings.concatenate({"file://", path}, context.temp_allocator))
	if old, is_known := trial.current[path]; is_known {
		syntax.release(old)
	}
	trial.current[path] = file
	return file
}

@(private = "file")
type_version :: proc(trial: ^Board_Trial, version: int, code: string, path := "/game/main.odin") {
	checking.show_document(&trial.board, hold(trial, path, code, version))
}

@(private = "file")
compile :: proc(trial: ^Board_Trial, source: string, path := "/game/main.odin", is_syntax_only := false, is_library := false) {
	context.allocator = context.temp_allocator
	marked, problem := testkit.parse_markers(source)
	testing.expect_value(trial.t, problem, "")
	file := trial.current[path]
	if file == nil || file.text != marked.text {
		file = hold(trial, path, marked.text)
	}
	compile_file(trial, file, source, is_syntax_only, is_library)
}

@(private = "file")
compile_file :: proc(trial: ^Board_Trial, file: ^syntax.File, source: string, is_syntax_only := false, is_library := false) {
	context.allocator = context.temp_allocator
	marked, _ := testkit.parse_markers(source)
	problems := marked_problems(marked)
	for &found in problems {
		found.is_syntax = is_syntax_only
	}
	result := checking.Result {
		accepted       = nil if is_syntax_only && len(problems) > 0 else slice.clone([]u64{compiler.fingerprint_of(file.text)}),
		covered        = slice.clone([]string{os.dir(file.path)}),
		is_syntax_only = is_syntax_only,
	}
	if len(problems) > 0 {
		result.files = slice.clone([]compiler.File_Problems{{file, is_library, problems[:]}})
	}
	checking.apply_result(&trial.board, result)
}

@(private = "file")
grey :: proc(trial: ^Board_Trial, source: string, path := "/game/main.odin", file_id := Maybe(syntax.File_Id){}) {
	context.allocator = context.temp_allocator
	marked, problem := testkit.parse_markers(source, []string{"hint", "lingering"})
	testing.expect_value(trial.t, problem, "")
	spans, lingering := make([dynamic]service.Span), make([dynamic]service.Span)
	for range in marked.ranges {
		append(&lingering if range.label == "lingering" else &spans, service.Span{range.start, range.end})
	}
	checking.grey_out(&trial.board, path, {file_id.? or_else trial.current[path].id, spans[:], lingering[:]}, "not compiled")
}

@(test)
greyed_code_stays_greyed_while_typing_inside_it :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nwhen false {\n\ta := 1\n}\n")
	expect_published(&trial)
	stale := trial.current["/game/main.odin"].id
	grey(&trial, "package game\nwhen false <hint: not compiled|{\n\ta := 1\n}|>\n")
	expect_published(&trial, "/game/main.odin version 1: package game\nwhen false <hint: not compiled|{\n\ta := 1\n}|>\n")
	type_version(&trial, 2, "package game\nwhen false {\n\ta := 123\n}\n")
	expect_published(&trial)
	checking.settle(&trial.board, trial.current["/game/main.odin"].id)
	expect_published(&trial, "/game/main.odin version 2: package game\nwhen false <hint: not compiled|{\n\ta := 123\n}|>\n")
	grey(&trial, "package game\nwhen false {\n\ta := 123\n}\n", file_id = stale)
	expect_published(&trial)
	grey(&trial, "package game\nwhen false {\n\ta := 123\n}\n")
	expect_published(&trial, "/game/main.odin version 2: package game\nwhen false {\n\ta := 123\n}\n")
}

@(test)
greying_stays_where_the_code_cannot_be_read :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nwhen false {\n\ta := 1\n}\nwhen true {\n}\n")
	expect_published(&trial)
	grey(&trial, "package game\nwhen false <hint: not compiled|{\n\ta := 1\n}|>\nwhen true {\n}\n")
	clear(&trial.published)
	type_version(&trial, 2, "package game\nwhen false {\n\ta := 1\n}\nwhen true {\n  \n}\n")
	clear(&trial.published)
	grey(&trial, "package game\n<lingering|when false {\n\ta := 1\n}\nwhen true {\n  \n}\n|>")
	expect_published(&trial)
	grey(&trial, "package game\n<lingering|when false {\n\ta := 1\n}|>\nwhen true <hint: not compiled|{\n  \n}|>\n")
	expect_published(&trial, "/game/main.odin version 2: package game\nwhen false <hint: not compiled|{\n\ta := 1\n}|>\nwhen true <hint: not compiled|{\n  \n}|>\n")
	grey(&trial, "package game\nwhen false {\n\ta := 1\n}\nwhen true {<hint: not compiled|\n  \n|>}\n")
	expect_published(&trial, "/game/main.odin version 2: package game\nwhen false {\n\ta := 1\n}\nwhen true {\n  \n}\n")
}

@(test)
greyed_code_stays_greyed_while_typing_right_beside_it :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nwhen a {\n}\n")
	grey(&trial, "package game\nwhen a <hint: not compiled|{\n}|>\n")
	clear(&trial.published)
	type_version(&trial, 2, "package game\nwhen a{\n}\n")
	checking.settle(&trial.board, trial.current["/game/main.odin"].id)
	expect_published(&trial, "/game/main.odin version 2: package game\nwhen a<hint: not compiled|{\n}|>\n")
	type_version(&trial, 3, "package game\nwhen a{\n}//x\n")
	checking.settle(&trial.board, trial.current["/game/main.odin"].id)
	expect_published(&trial, "/game/main.odin version 3: package game\nwhen a<hint: not compiled|{\n}|>//x\n")
}

@(test)
greyed_code_between_the_places_of_one_edit_stays_greyed :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nname := 1\nwhen a {\n\tB :: 1\n}\nrun :: proc() { name = 2 }\n")
	grey(&trial, "package game\nname := 1\nwhen a <hint: not compiled|{\n\tB :: 1\n}|>\nrun :: proc() { name = 2 }\n")
	clear(&trial.published)
	type_version(&trial, 2, "package game\ntitle := 1\nwhen a {\n\tB :: 1\n}\nrun :: proc() { title = 2 }\n")
	checking.settle(&trial.board, trial.current["/game/main.odin"].id)
	expect_published(&trial, "/game/main.odin version 2: package game\ntitle := 1\nwhen a <hint: not compiled|{\n\tB :: 1\n}|>\nrun :: proc() { title = 2 }\n")
	type_version(&trial, 3, "package game\ntitle := 1\nwhen x {\n\twhen a {\n\t\tB :: 1\n\t}\n}\nrun :: proc() { title = 2 }\n")
	checking.settle(&trial.board, trial.current["/game/main.odin"].id)
	expect_published(&trial, "/game/main.odin version 3: package game\ntitle := 1\nwhen x {\n\twhen a <hint: not compiled|{\n\t\tB :: 1\n\t}|>\n}\nrun :: proc() { title = 2 }\n")
}

@(test)
closing_a_document_ends_the_greying :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\n")
	grey(&trial, "<hint: not compiled|package game|>\n")
	clear(&trial.published)
	checking.close_document(&trial.board, "/game/main.odin")
	expect_published(&trial, "/game/main.odin: package game\n")
}

@(private = "file")
warn :: proc(trial: ^Board_Trial, source: string, causes: []service.Coroutine_Cause = nil, file_id := Maybe(syntax.File_Id){}) {
	context.allocator = context.temp_allocator
	marked, problem := testkit.parse_markers(source)
	testing.expect_value(trial.t, problem, "")
	problems := make([dynamic]service.Coroutine_Problem)
	for range in marked.ranges {
		append(&problems, service.Coroutine_Problem{{range.start, range.end}, range.message, range.label == "hint", causes})
	}
	path := "/game/main.odin"
	checking.warn_about_coroutines(&trial.board, path, {file_id.? or_else trial.current[path].id, problems[:]})
}

@(test)
warnings_about_coroutines_move_with_the_code :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nrun :: proc() {\ndefer a()\nwait()\ny := 1\n}\n")
	stale := trial.current["/game/main.odin"].id
	warn(&trial, "package game\nrun :: proc() {\n<warning: skipped|defer a()|>\nwait()\n<hint: never pauses|y|> := 1\n}\n")
	expect_published(&trial, "/game/main.odin version 1: package game\nrun :: proc() {\n<warning: skipped|defer a()|>\nwait()\n<hint: never pauses|y|> := 1\n}\n")
	type_version(&trial, 2, "package game\n\nrun :: proc() {\ndefer a()\nwait()\ny := 1\n}\n")
	expect_published(&trial)
	warn(&trial, "package game\n\nrun :: proc() {\ndefer a()\nwait()\ny := 1\n}\n", file_id = stale)
	expect_published(&trial)
	warn(&trial, "package game\n\nrun :: proc() {\n<warning: skipped|defer a()|>\nwait()\n<hint: never pauses|y|> := 1\n}\n")
	expect_published(&trial)
	type_version(&trial, 3, "package game\n\nrun :: proc() {\ndefer b()\nwait()\ny := 1\n}\n")
	checking.settle(&trial.board, trial.current["/game/main.odin"].id)
	expect_published(&trial, "/game/main.odin version 3: package game\n\nrun :: proc() {\ndefer b()\nwait()\n<hint: never pauses|y|> := 1\n}\n")
	checking.close_document(&trial.board, "/game/main.odin")
	expect_published(&trial, "/game/main.odin: package game\n\nrun :: proc() {\ndefer b()\nwait()\ny := 1\n}\n")
}

@(test)
the_place_of_the_pause_is_shown_with_the_warning :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	code := "package game\nrun :: proc() {\ndefer a()\nwait()\n}\n"
	type_version(&trial, 1, code)
	file := trial.current["/game/main.odin"]
	at := strings.index(code, "wait()")
	causes := []service.Coroutine_Cause{{{at, at + 6}, file.path, file.id, {uri = file.uri}, "can pause here"}}
	warn(&trial, "package game\nrun :: proc() {\n<warning: skipped|defer a()|>\nwait()\n}\n", causes)
	testing.expect_value(t, len(trial.published), 1)
	related := trial.last.diagnostics[0].related_information
	if testing.expect_value(t, len(related), 1) {
		testing.expect_value(t, related[0].message, "can pause here")
		testing.expect_value(t, related[0].location.range.start, lsp.Position{3, 0})
	}
	warn(&trial, "package game\nrun :: proc() {\n<warning: skipped|defer a()|>\nwait()\n}\n", causes)
	testing.expect_value(t, len(trial.published), 1)
	warn(&trial, "package game\nrun :: proc() {\n<warning: skipped|defer a()|>\nwait()\n}\n")
	testing.expect_value(t, len(trial.published), 2)
}

@(test)
syntax_errors_appear_before_the_compiler_ran :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nx := 1\n")
	expect_published(&trial)
	type_version(&trial, 2, "package game\nx := )\n")
	testing.expect_value(t, len(trial.published), 1)
	testing.expect(t, strings.has_prefix(trial.published[0], "/game/main.odin version 2: package game\nx := <error: "))
	clear(&trial.published)
	type_version(&trial, 3, "package game\nx := 1\n")
	expect_published(&trial, "/game/main.odin version 3: package game\nx := 1\n")
}

@(test)
a_clean_document_is_confirmed_once_it_was_checked :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\n")
	compile(&trial, "package game\n")
	expect_published(&trial, "/game/main.odin version 1: package game\n")
	checking.settle(&trial.board, max(syntax.File_Id))
	compile(&trial, "package game\n")
	expect_published(&trial)
}

@(test)
a_document_that_is_never_compiled_is_confirmed_at_the_end :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package fmt\n", "/odin/core/fmt/fmt.odin")
	checking.settle(&trial.board, max(syntax.File_Id))
	expect_published(&trial, "/odin/core/fmt/fmt.odin version 1: package fmt\n")
}

@(test)
compiler_errors_stay_quietly_until_the_next_check :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nx: int = \"a\"\n")
	compile(&trial, "package game\nx: int = <error: Cannot convert|\"a\"|>\n")
	expect_published(&trial, "/game/main.odin version 1: package game\nx: int = <error: Cannot convert|\"a\"|>\n")
	type_version(&trial, 2, "package game\n\nx: int = \"a\"\n")
	expect_published(&trial)
	compile(&trial, "package game\n\nx: int = <error: Cannot convert|\"a\"|>\n")
	expect_published(&trial, "/game/main.odin version 2: package game\n\nx: int = <error: Cannot convert|\"a\"|>\n")
	type_version(&trial, 3, "package game\n\nx: int = 1\n")
	expect_published(&trial)
	compile(&trial, "package game\n\nx: int = 1\n")
	expect_published(&trial, "/game/main.odin version 3: package game\n\nx: int = 1\n")
}

@(test)
type_errors_survive_a_syntax_error_elsewhere :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nx: int = \"a\"\n")
	compile(&trial, "package game\nx: int = <error: Cannot convert|\"a\"|>\n")
	clear(&trial.published)
	type_version(&trial, 2, "package game\nx: int = \"a\"\ny := )\n")
	testing.expect_value(t, len(trial.published), 1)
	shown := trial.published[0]
	testing.expect(t, strings.contains(shown, "x: int = <error: Cannot convert|\"a\"|>\ny := <error: "))
	compile(&trial, "package game\nx: int = \"a\"\ny := <error: Expected an operand|)|>\n", is_syntax_only = true)
	testing.expect_value(t, len(trial.published), 1)
}

@(test)
the_compiler_adds_syntax_errors_that_the_parser_accepts :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nimport \"core:gone\"\nx := )\n")
	clear(&trial.published)
	compile(&trial, "package game\nimport <error: Path does not exist|\"core:gone\"|>\nx := <error: Another wording|)|>\n", is_syntax_only = true)
	testing.expect_value(t, len(trial.published), 1)
	testing.expect(t, strings.contains(trial.published[0], "<error: Path does not exist|\"core:gone\"|>"))
	testing.expect(t, !strings.contains(trial.published[0], "Another wording"))
	type_version(&trial, 2, "package game\nimport \"core:gone\"\nx := 1\n")
	testing.expect(t, !strings.contains(trial.published[1], "Another wording"))
}

@(test)
the_compiler_overrules_the_parser :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nx := )\n")
	clear(&trial.published)
	compile(&trial, "package game\nx := )\n")
	expect_published(&trial, "/game/main.odin version 1: package game\nx := )\n")
}

@(test)
errors_in_files_that_are_not_open_are_shown_and_cleared :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	compile(&trial, "package game\nx: int = <error: Cannot convert|\"a\"|>\n", "/game/player.odin")
	expect_published(&trial, "/game/player.odin: package game\nx: int = <error: Cannot convert|\"a\"|>\n")
	compile(&trial, "package game\nx: int = 1\n", "/game/player.odin")
	expect_published(&trial, "/game/player.odin: package game\nx: int = 1\n")
	compile(&trial, "package game\nx: int = 1\n", "/game/player.odin")
	expect_published(&trial)
}

@(test)
a_result_for_older_text_is_moved_to_the_newest_text :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nx: int = \"a\"\n")
	old := syntax.retain(trial.current["/game/main.odin"])
	defer syntax.release(old)
	type_version(&trial, 2, "package game\n\n\nx: int = \"a\"\n")
	context.allocator = context.temp_allocator
	marked, _ := testkit.parse_markers("package game\nx: int = <error: Cannot convert|\"a\"|>\n")
	problems := marked_problems(marked)
	checking.apply_result(&trial.board, {files = {{old, false, problems[:]}}, covered = {"/game"}})
	expect_published(&trial, "/game/main.odin version 2: package game\n\n\nx: int = <error: Cannot convert|\"a\"|>\n")
}

@(test)
a_closed_document_keeps_the_errors_of_its_saved_text :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nx := )\n")
	shown := trial.published[0]
	clear(&trial.published)
	checking.close_document(&trial.board, "/game/main.odin")
	without_version, _ := strings.replace(shown, " version 1", "", 1, context.temp_allocator)
	expect_published(&trial, without_version)
	checking.keep_only(&trial.board, {"/tools"}, false)
	expect_published(&trial, "/game/main.odin: package game\nx := )\n")
}

@(test)
uninteresting_packages_and_deleted_files_are_cleared :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	compile(&trial, "x := <error: Undeclared|y|>\n", "/game/player.odin")
	compile(&trial, "x := <error: Undeclared|y|>\n", "/odin/core/fmt/fmt.odin", is_library = true)
	clear(&trial.published)
	checking.keep_only(&trial.board, {"/game"}, true)
	expect_published(&trial)
	checking.keep_only(&trial.board, {"/game"}, false)
	expect_published(&trial, "/odin/core/fmt/fmt.odin: x := y\n")
	checking.remove_file(&trial.board, "/game/player.odin")
	expect_published(&trial, "/game/player.odin: x := y\n")
}

@(test)
findings_can_be_forgotten_while_syntax_errors_stay :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nx: int = \"a\"\n")
	compile(&trial, "package game\nx: int = <error: Cannot convert|\"a\"|>\n")
	compile(&trial, "x := <error: Undeclared|y|>\n", "/tools/player.odin")
	clear(&trial.published)
	checking.forget_findings(&trial.board)
	slice.sort(trial.published[:])
	expect_published(&trial, "/game/main.odin version 1: package game\nx: int = \"a\"\n", "/tools/player.odin: x := y\n")
}

@(test)
details_follow_what_the_editor_understands :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	send :: proc(trial: ^Board_Trial, version: int) -> lsp.Diagnostic {
		type_version(trial, version, "package game\nheal :: proc() {}\nheal :: proc() {}\n")
		main := trial.current["/game/main.odin"]
		first := strings.index(main.text, "heal")
		second := strings.last_index(main.text, "heal")
		related := []compiler.Related{{path = main.path, start = first, end = first + 4, message = "here", location = {uri = main.uri}, version = main.id}}
		problems := []compiler.Problem{{start = second, end = second + 4, severity = .Error, message = "Redeclaration of 'heal'", tags = {.Unnecessary}, related = related}}
		checking.apply_result(&trial.board, {files = {{main, false, problems}}, covered = {"/game"}})
		return trial.last.diagnostics[0]
	}
	diagnostic := send(&trial, 1)
	testing.expect_value(t, diagnostic.source, "odin")
	testing.expect(t, slice.equal(diagnostic.tags, []lsp.Diagnostic_Tag{.Unnecessary}))
	testing.expect_value(t, diagnostic.message, "Redeclaration of 'heal'")
	if testing.expect_value(t, len(diagnostic.related_information), 1) {
		main := trial.current["/game/main.odin"]
		location := diagnostic.related_information[0].location
		testing.expect_value(t, location.uri, "file:///game/main.odin")
		testing.expect_value(t, main.text[text.offset_at(main.text, main.lines, location.range.start, trial.client.encoding):][:4], "heal")
	}
	trial.client.capabilities = {}
	diagnostic = send(&trial, 2)
	testing.expect_value(t, len(diagnostic.tags), 0)
	testing.expect_value(t, len(diagnostic.related_information), 0)
	testing.expect_value(t, diagnostic.message, "Redeclaration of 'heal'\n\there: main.odin:2:1")
}

@(test)
related_locations_follow_edits_of_their_file :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	related_name :: proc(trial: ^Board_Trial, player: ^syntax.File) -> string {
		related := trial.last.diagnostics[0].related_information
		if len(related) == 0 {
			return "nothing"
		}
		start := text.offset_at(player.text, player.lines, related[0].location.range.start, trial.client.encoding)
		end := text.offset_at(player.text, player.lines, related[0].location.range.end, trial.client.encoding)
		return player.text[start:end]
	}
	type_version(&trial, 1, "package game\nheal :: proc() {}\n", "/game/player.odin")
	type_version(&trial, 1, "package game\nheal :: proc() {}\n")
	main, player := trial.current["/game/main.odin"], trial.current["/game/player.odin"]
	outdated := player.id
	start := strings.index(main.text, "heal")
	related := []compiler.Related{{path = player.path, start = start, end = start + 4, message = "here", location = {uri = player.uri}, version = player.id}}
	problems := []compiler.Problem{{start = start, end = start + 4, severity = .Error, message = "Redeclaration", related = related}}
	checking.apply_result(&trial.board, {files = {{main, false, problems}}, covered = {"/game"}})

	type_version(&trial, 2, "package game\n\nheal :: proc() {}\n", "/game/player.odin")
	type_version(&trial, 2, "package game\nheal :: proc() {}\n")
	checking.settle(&trial.board, max(syntax.File_Id))
	checking.show_document(&trial.board, trial.current["/game/main.odin"])
	testing.expect_value(t, related_name(&trial, trial.current["/game/player.odin"]), "heal")

	type_version(&trial, 3, "package game\n\nrestore :: proc() {}\n", "/game/player.odin")
	type_version(&trial, 3, "package game\nheal :: proc() {}\n")
	checking.settle(&trial.board, max(syntax.File_Id))
	testing.expect_value(t, related_name(&trial, trial.current["/game/player.odin"]), "nothing")

	late_place := []compiler.Related{{path = "/game/player.odin", start = start, end = start + 4, message = "here", location = {uri = "file:///game/player.odin"}, version = outdated}}
	late := []compiler.Problem{{start = start, end = start + 4, severity = .Error, message = "Redeclaration", related = late_place}}
	checking.apply_result(&trial.board, {files = {{trial.current["/game/main.odin"], false, late}}, covered = {"/game"}})
	testing.expect_value(t, related_name(&trial, trial.current["/game/player.odin"]), "nothing")
}

@(test)
repeated_checks_reuse_the_memory_of_old_errors :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nx: int = \"a\"\ny: int = \"b\"\n")
	compile(&trial, "package game\nx: int = <error: Cannot convert|\"a\"|>\ny: int = <error: Cannot convert|\"b\"|>\n")
	entry := trial.board.entries["/game/main.odin"]
	after_one_check := entry.found.arena.total_used
	for _ in 0 ..< 1_000 {
		compile(&trial, "package game\nx: int = <error: Cannot convert|\"a\"|>\ny: int = <error: Cannot convert|\"b\"|>\n")
		compile(&trial, "package game\nx: int = \"a\"\ny: int = <error: Expected|\"b\"|>\n", is_syntax_only = true)
	}
	testing.expect(t, entry.found.arena.total_used < 4 * after_one_check)
}

@(test)
code_the_compiler_accepted_stays_accepted_after_an_undo :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nx := )\n")
	compile(&trial, "package game\nx := )\n")
	clear(&trial.published)
	type_version(&trial, 2, "package game\nx := )\n")
	checking.settle(&trial.board, max(syntax.File_Id))
	expect_published(&trial, "/game/main.odin version 2: package game\nx := )\n")
}

@(test)
the_compiler_may_accept_a_text_after_it_was_typed_again :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\nx := )\n")
	checked := syntax.retain(trial.current["/game/main.odin"])
	defer syntax.release(checked)
	type_version(&trial, 2, "package game\nx := )\n")
	clear(&trial.published)
	compile_file(&trial, checked, "package game\nx := )\n")
	expect_published(&trial, "/game/main.odin version 2: package game\nx := )\n")
}

@(test)
a_finished_request_confirms_only_what_it_has_seen :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	type_version(&trial, 1, "package game\n")
	seen := trial.current["/game/main.odin"].id
	type_version(&trial, 2, "package game\nx := 1\n")
	checking.settle(&trial.board, seen)
	expect_published(&trial)
	checking.settle(&trial.board, trial.current["/game/main.odin"].id)
	expect_published(&trial, "/game/main.odin version 2: package game\nx := 1\n")
}

@(test)
a_file_without_any_code_has_no_errors :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	for code, i in ([]string{"", "\n", " \t\r\n\r\n"}) {
		type_version(&trial, i, code)
		testing.expectf(t, len(trial.last.diagnostics) == 0, "%q has errors", code)
	}
	type_version(&trial, 3, "\nx := 1\n")
	testing.expect(t, len(trial.last.diagnostics) > 0, "the package declaration is not missed")
}

@(private = "file")
GENERIC :: "/game/lib/lib.odin"

@(private = "file")
check_generic :: proc(trial: ^Board_Trial, covered: []string, calls: ..string) {
	context.allocator = context.temp_allocator
	file := trial.current[GENERIC]
	if file == nil {
		file = hold(trial, GENERIC, "x := y\n")
	}
	result := checking.Result {
		covered = covered,
	}
	if len(calls) > 0 {
		related := make([]compiler.Related, len(calls))
		for path, i in calls {
			uri := strings.concatenate({"file://", path})
			related[i] = {path = path, message = "instantiated as 'f($T=int)'", location = {uri = uri}, is_call_site = true}
		}
		problems := make([]compiler.Problem, 1)
		problems[0] = {start = 5, end = 6, severity = .Error, message = "Undeclared\ninstantiated as 'f($T=int)'", related = related}
		result.files = slice.clone([]compiler.File_Problems{{file, false, problems}})
	}
	checking.apply_result(&trial.board, result)
}

@(private = "file")
SHOWN_ERROR :: "/game/lib/lib.odin: x := <error: Undeclared|y|>\n"

@(private = "file")
CLEARED_ERROR :: "/game/lib/lib.odin: x := y\n"

@(test)
an_error_in_generic_code_stays_until_its_call_is_checked_again :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	check_generic(&trial, {"/game/lib", "/game/use"}, "/game/use/use.odin")
	expect_published(&trial, SHOWN_ERROR)
	check_generic(&trial, {"/game/lib"})
	check_generic(&trial, {"/game/lib", "/game/other"})
	expect_published(&trial)
	check_generic(&trial, {"/game/lib", "/game/use"})
	expect_published(&trial, CLEARED_ERROR)
}

@(test)
an_error_from_two_calls_is_shown_once_and_stays_until_both_are_checked :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	check_generic(&trial, {"/game/lib", "/game/use"}, "/game/use/use.odin")
	check_generic(&trial, {"/game/lib", "/game/tool"}, "/game/tool/tool.odin")
	testing.expect_value(t, len(trial.board.entries[GENERIC].found.items), 1)
	clear(&trial.published)
	check_generic(&trial, {"/game/lib", "/game/use"})
	testing.expect_value(t, len(trial.board.entries[GENERIC].found.items), 1)
	check_generic(&trial, {"/game/lib", "/game/tool"})
	testing.expect(t, GENERIC not_in trial.board.entries)
}

@(test)
removing_the_calling_file_removes_the_error_of_the_generic_code :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	check_generic(&trial, {"/game/lib", "/game/use"}, "/game/use/use.odin")
	expect_published(&trial, SHOWN_ERROR)
	checking.remove_file(&trial.board, "/game/use/use.odin")
	expect_published(&trial, CLEARED_ERROR)
}

@(test)
forgetting_the_calling_package_removes_the_error_of_the_generic_code :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)
	check_generic(&trial, {"/game/lib", "/game/use"}, "/game/use/use.odin")
	expect_published(&trial, SHOWN_ERROR)
	checking.keep_only(&trial.board, {"/game/lib", "/game/use"}, false)
	expect_published(&trial)
	checking.keep_only(&trial.board, {"/game/lib"}, false)
	expect_published(&trial, CLEARED_ERROR)
}

@(private = "file")
report_elsewhere :: proc(trial: ^Board_Trial, code, message: string, path := "/game/main.odin") {
	context.allocator = context.temp_allocator
	marked, problem := testkit.parse_markers(code)
	testing.expect_value(trial.t, problem, "")
	file := syntax.create(&trial.files, path, 0, marked.text, strings.concatenate({"file://", path}))
	defer syntax.release(file)
	result: checking.Result
	problems := []compiler.Problem{{start = marked.ranges[0].start, end = marked.ranges[0].end, severity = .Error, message = message, label = "windows"}}
	result.files = {{file = file, problems = problems}}
	checking.apply_elsewhere(&trial.board, result)
}

@(test)
errors_of_another_profile_outlast_a_round_that_read_older_text :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)

	type_version(&trial, 1, "package game\nx := y\n")
	clear(&trial.published)
	report_elsewhere(&trial, "package game\nx := <error|y|>\n", "Undeclared name: y")
	expect_published(&trial, "/game/main.odin version 1: package game\nx := <error: [windows] Undeclared name: y|y|>\n")
	type_version(&trial, 2, "package game\nx := y\n\n")
	clear(&trial.published)
	report_elsewhere(&trial, "package game\nx := <error|y|>\n", "Undeclared name: y")
	expect_published(&trial)
}

@(test)
a_fixed_error_does_not_come_back_as_one_of_another_profile :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)

	compile(&trial, "package game\nx := <error: Undeclared name: y|y|>\n")
	report_elsewhere(&trial, "package game\nx := <error|y|>\n", "Undeclared name: y")
	expect_published(&trial, "/game/main.odin: package game\nx := <error: Undeclared name: y|y|>\n")
	compile(&trial, "package game\nx := y\n")
	expect_published(&trial, "/game/main.odin: package game\nx := y\n")
}

@(test)
an_error_that_only_another_profile_has_stays_after_the_active_check :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)

	hold(&trial, "/game/main.odin", "package game\nx := y\n")
	report_elsewhere(&trial, "package game\nx := <error|y|>\n", "Undeclared name: y")
	clear(&trial.published)
	compile(&trial, "package game\nx := y\n")
	expect_published(&trial)
}

@(test)
removing_a_file_removes_the_errors_of_other_profiles_too :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)

	hold(&trial, "/game/main.odin", "package game\nx := y\n")
	report_elsewhere(&trial, "package game\nx := <error|y|>\n", "Undeclared name: y")
	clear(&trial.published)
	checking.remove_file(&trial.board, "/game/main.odin")
	expect_published(&trial, "/game/main.odin: package game\nx := y\n")
}

@(test)
errors_of_a_closed_file_move_with_the_text_another_profile_read :: proc(t: ^testing.T) {
	trial: Board_Trial
	begin_board(&trial, t)
	defer end_board(&trial)

	compile(&trial, "package game\nx := <error: Undeclared name: y|y|>\n")
	clear(&trial.published)
	hold(&trial, "/game/main.odin", "package game\n\n\nx := y\nz := w\n")
	report_elsewhere(&trial, "package game\n\n\nx := y\nz := <error|w|>\n", "Undeclared name: w")
	expect_published(&trial, "/game/main.odin: package game\n\n\nx := <error: Undeclared name: y|y|>\nz := <error: [windows] Undeclared name: w|w|>\n")
}
