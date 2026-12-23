package unit_tests

import "../../src/lsp"
import "../../src/request"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "base:runtime"
import "core:fmt"
import "core:log"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
Word_Use :: struct {
	file:       ^syntax.File,
	start, end: int,
}

@(private = "file")
is_word_character :: proc(character: byte) -> bool {
	switch character {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_':
		return true
	}
	return false
}

@(private = "file")
word_at :: proc(code: string, offset: int) -> string {
	start, end := offset, offset
	for start > 0 && is_word_character(code[start - 1]) {
		start -= 1
	}
	for end < len(code) && is_word_character(code[end]) {
		end += 1
	}
	return code[start:end]
}

@(private = "file")
uses_of_word_at :: proc(ctx: ^request.Context, position: lsp.Position) -> []Word_Use {
	word := word_at(ctx.file.text, request.offset_at(ctx, position))
	uses := make([dynamic]Word_Use)
	if word == "" {
		return nil
	}
	for root in ctx.view.settings.roots {
		for found in workspace.list_packages(root) {
			for path in request.package_files(ctx, found.directory) {
				file := request.file_at(ctx, path)
				for start := 0; start < len(file.text); {
					next := strings.index(file.text[start:], word)
					if next < 0 {
						break
					}
					start += next
					if word_at(file.text, start) == word {
						append(&uses, Word_Use{file, start, start + len(word)})
					}
					start += len(word)
				}
			}
		}
	}
	return uses[:]
}

@(private = "file")
first_declaration :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> []lsp.Location {
	for use in uses_of_word_at(ctx, params.position) {
		if strings.has_prefix(use.file.text[use.end:], " ::") {
			locations := make([]lsp.Location, 1)
			locations[0] = request.location_of(ctx, use.file, use.start, use.end)
			return locations
		}
	}
	return nil
}

@(private = "file")
every_use :: proc(ctx: ^request.Context, params: lsp.Reference_Params) -> []lsp.Location {
	uses := uses_of_word_at(ctx, params.position)
	locations := make([]lsp.Location, len(uses))
	for use, i in uses {
		locations[i] = request.location_of(ctx, use.file, use.start, use.end)
	}
	return locations
}

@(private = "file")
rename_every_use :: proc(ctx: ^request.Context, params: lsp.Rename_Params) -> Maybe(lsp.Workspace_Edit) {
	changes := make(map[string][]lsp.Text_Edit)
	for use in uses_of_word_at(ctx, params.position) {
		edits := make([dynamic]lsp.Text_Edit)
		append(&edits, ..changes[use.file.uri])
		append(&edits, lsp.Text_Edit{request.range_of(ctx, use.file, use.start, use.end), params.new_name})
		changes[use.file.uri] = edits[:]
	}
	return lsp.Workspace_Edit{changes = changes}
}

@(private = "file")
hover_word :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> Maybe(lsp.Hover) {
	word := word_at(ctx.file.text, request.offset_at(ctx, params.position))
	if word == "" {
		return nil
	}
	return lsp.Hover{contents = {lsp.PLAIN_TEXT, word}}
}

@(private = "file")
complete_words :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
	items := make([dynamic]lsp.Completion_Item)
	append(&items, lsp.Completion_Item{label = "restore"}, lsp.Completion_Item{label = "health", insert_text = "health()"})
	cursor := request.offset_at(ctx, params.position)
	imported := lsp.Completion_Item {
		label = "clamp",
	}
	imported.text_edit = lsp.Text_Edit{request.range_of(ctx, ctx.file, cursor, cursor), "math.clamp()"}
	top := request.range_of(ctx, ctx.file, 0, 0)
	imported.additional_text_edits = make([]lsp.Text_Edit, 1)
	imported.additional_text_edits[0] = {top, "import \"core:math\"\n"}
	append(&items, imported)
	return {items = items[:]}
}

@(private = "file")
offer_actions :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	start, end := request.offset_at(ctx, params.range.start), request.offset_at(ctx, params.range.end)
	selected := ctx.file.text[start:end]
	edits := make([]lsp.Text_Edit, 1)
	edits[0] = {params.range, strings.concatenate({"(", selected, ")"})}
	changes := make(map[string][]lsp.Text_Edit)
	changes[ctx.file.uri] = edits

	actions := make([dynamic]lsp.Code_Action)
	kind := params.ctx.only[0]
	append(&actions, lsp.Code_Action{title = "Wrap", kind = kind, edit = lsp.Workspace_Edit{changes = changes}})
	if kind == lsp.QUICK_FIX {
		append(&actions, lsp.Code_Action{title = "Misfiled", edit = lsp.Workspace_Edit{changes = changes}})
	}
	append(&actions, lsp.Code_Action{title = "Inline", kind = kind, disabled = lsp.Disabled_Reason{"speed is reassigned"}})
	return actions[:]
}

@(private = "file")
WORD_METHODS := []request.Method {
	request.method("textDocument/definition", first_declaration),
	request.method("textDocument/references", every_use),
	request.method("textDocument/rename", rename_every_use),
	request.method("textDocument/hover", hover_word),
}

@(private = "file")
WORD_FEATURES := []request.Feature {
	{methods = WORD_METHODS, completion = {complete = complete_words}, code_actions = {offer = offer_actions}},
}

@(private = "file")
Trial :: struct {
	verdict:  testing.T,
	client:   ^testkit.Client,
	output:   strings.Builder,
	location: runtime.Source_Code_Location,
}

@(private = "file")
begin_trial :: proc(trial: ^Trial, source: string, features := WORD_FEATURES) {
	files, problem := testkit.parse_project(source)
	assert(problem == "", problem)
	options := testkit.default_options()
	options.features = features
	trial.client = testkit.start_in_process_server(&trial.verdict, files, options)
	trial.output = strings.builder_make(runtime.heap_allocator())
}

@(private = "file")
recording_logger :: proc(trial: ^Trial) -> log.Logger {
	return {
		procedure = proc(data: rawptr, level: log.Level, text: string, options: log.Options, location := #caller_location) {
			trial := (^Trial)(data)
			fmt.sbprintln(&trial.output, text)
			trial.location = location
		},
		data = trial,
		lowest_level = .Debug,
	}
}

@(private = "file")
expect_verdict :: proc(t: ^testing.T, trial: ^Trial, message: string = "", loc := #caller_location) {
	output := strings.to_string(trial.output)
	if message == "" {
		testing.expectf(t, trial.verdict.error_count == 0, "should pass, but reported:\n%s", output, loc = loc)
		return
	}
	testing.expect(t, trial.verdict.error_count > 0, "should fail, but passed", loc = loc)
	testing.expectf(t, strings.contains(output, message), "the report lacks\n%s\nand says\n%s", message, output, loc = loc)
	testing.expectf(t, strings.has_suffix(trial.location.file_path, "testkit_test.odin"), "the report points to %v", trial.location, loc = loc)
}

@(private = "file")
end_trial :: proc(trial: ^Trial) {
	testkit.disconnect(trial.client)
	strings.builder_destroy(&trial.output)
}

@(private = "file")
TWO_FILES :: `
=== game/player.odin
package game

<def|heal|> :: proc() {}
=== main.odin
package main

main :: proc() { game.he<|>al() }
`

@(test)
location_checks_pass_across_files :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	trial: Trial
	begin_trial(&trial, TWO_FILES)
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		testkit.expect_definition(trial.client, TWO_FILES)
		testkit.expect_references(trial.client, `
=== game/player.odin
package game

<ref|heal|> :: proc() {}
=== main.odin
package main

main :: proc() { game.<ref|he<|>al|>() }
`)
	}
	expect_verdict(t, &trial)
}

@(test)
location_checks_show_expected_and_actual_markers :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := `package game

<ref|speed|> := 10

stop :: proc() -> int { speed := 0; return sp<|>eed }
`
	trial: Trial
	begin_trial(&trial, source)
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		testkit.expect_references(trial.client, source)
	}
	expect_verdict(t, &trial, `--- expected
package game

<ref|speed|> := 10

stop :: proc() -> int { speed := 0; return sp<|>eed }

--- actual
package game

<ref|speed|> := 10

stop :: proc() -> int { <ref|speed|> := 0; return <ref|sp<|>eed|> }
`)
}

@(test)
unsupported_methods_fail_the_check :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := "package game\n\n<def|heal|> :: proc() { he<|>al() }\n"
	trial: Trial
	begin_trial(&trial, source)
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		testkit.expect_type_definition(trial.client, source)
	}
	expect_verdict(t, &trial, "textDocument/typeDefinition failed")
}

@(test)
malformed_test_code_fails_the_check :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	trial: Trial
	begin_trial(&trial, "package game\n")
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		testkit.expect_definition(&trial.verdict, "package game\n<def|heal :: proc() {}\n")
	}
	expect_verdict(t, &trial, "marker <def| is never closed")
}

@(test)
rename_checks_compare_every_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	before := "\n=== game/player.odin\npackage game\n\nheal :: proc() {}\n=== main.odin\npackage main\n\nmain :: proc() { game.heal() }\n"
	passing, failing: Trial
	begin_trial(&passing, before)
	defer end_trial(&passing)
	{
		context.logger = recording_logger(&passing)
		testkit.expect_rename(passing.client, to = "restore", diff = `
=== game/player.odin
 package game

-he<|>al :: proc() {}
+restore :: proc() {}
=== main.odin
 package main

-main :: proc() { game.heal() }
+main :: proc() { game.restore() }
`)
	}
	expect_verdict(t, &passing)

	begin_trial(&failing, before)
	defer end_trial(&failing)
	{
		context.logger = recording_logger(&failing)
		testkit.expect_rename(failing.client, to = "restore", diff = `
=== game/player.odin
 package game

-he<|>al :: proc() {}
+restore :: proc() {}
=== main.odin
 package main

 main :: proc() { game.heal() }
`)
	}
	expect_verdict(t, &failing, `--- actual
=== game/player.odin
 package game

-he<|>al :: proc() {}
+restore :: proc() {}
=== main.odin
 package main

-main :: proc() { game.heal() }
+main :: proc() { game.restore() }
`)
}

@(test)
completion_checks_name_what_is_missing_and_unwanted :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := "package game\n\nmain :: proc() { player.<|> }\n"
	passing, failing: Trial
	begin_trial(&passing, source)
	defer end_trial(&passing)
	{
		context.logger = recording_logger(&passing)
		testkit.expect_completions(passing.client, source, includes = {"health", "restore"}, excludes = {"main"})
	}
	expect_verdict(t, &passing)

	begin_trial(&failing, source)
	defer end_trial(&failing)
	{
		context.logger = recording_logger(&failing)
		testkit.expect_completions(failing.client, source, includes = {"armor"}, excludes = {"restore"})
	}
	expect_verdict(t, &failing, "missing: [\"armor\"]\nunwanted: [\"restore\"]\noffered: clamp, health, restore")
}

@(test)
accepting_a_completion_applies_all_its_edits :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	plain, imported, absent: Trial
	begin_trial(&plain, "main :: proc() { he }\n")
	defer end_trial(&plain)
	{
		context.logger = recording_logger(&plain)
		testkit.expect_completion_edit(plain.client, accept = "health", diff = `
-main :: proc() { he<|> }
+main :: proc() { health() }
`)
	}
	expect_verdict(t, &plain)

	begin_trial(&imported, "main :: proc() {  }\n")
	defer end_trial(&imported)
	{
		context.logger = recording_logger(&imported)
		testkit.expect_completion_edit(imported.client, accept = "clamp", diff = `
+import "core:math"
-main :: proc() { <|> }
+main :: proc() { math.clamp() }
`)
	}
	expect_verdict(t, &imported)

	begin_trial(&absent, "main :: proc() { he }\n")
	defer end_trial(&absent)
	{
		context.logger = recording_logger(&absent)
		testkit.expect_completion_edit(absent.client, accept = "armor", diff = " main :: proc() { he<|> }\n")
	}
	expect_verdict(t, &absent, `"armor" is not offered at <|>.`)
}

@(test)
hover_checks_show_the_text_that_was_found :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := "package game\n\nsp<|>eed := 10\n"
	passing, failing: Trial
	begin_trial(&passing, source)
	defer end_trial(&passing)
	{
		context.logger = recording_logger(&passing)
		testkit.expect_hover(passing.client, source, "speed")
	}
	expect_verdict(t, &passing)

	begin_trial(&failing, source)
	defer end_trial(&failing)
	{
		context.logger = recording_logger(&failing)
		testkit.expect_hover(failing.client, source, "speed: int")
	}
	expect_verdict(t, &failing, "--- expected\nspeed: int\n--- actual\nspeed")
}

@(test)
code_action_checks_apply_the_edit_to_the_selection :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	before := "package game\n\nspeed := 1 + 2\n"
	diff := `
 package game

-speed := <sel|1 + 2|>
+speed := (1 + 2)
`
	trial: Trial
	begin_trial(&trial, before)
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		testkit.expect_refactoring(trial.client, title = "Wrap", diff = diff)
		testkit.expect_quick_fix(trial.client, title = "Wrap", diff = diff)
		testkit.expect_refused_refactoring(trial.client, title = "Inline", reason = "speed is reassigned", source = "package game\n\nsp<|>eed := 1 + 2\n")
	}
	expect_verdict(t, &trial)
}

@(test)
code_action_checks_explain_why_they_fail :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	before := "package game\n\nspeed := 1 + 2\n"
	cases := []struct {title, name, message: string}{
		{"Extract", "", `"Extract" is not offered here`},
		{"Inline", "", `"Inline" is refused: speed is reassigned`},
		{"Wrap", "", "-speed := <sel|1 + 2|>\n+speed := (1 + 2)"},
		{"Wrap", "total", testkit.RENAME_COMMAND},
	}
	for c in cases {
		trial: Trial
		begin_trial(&trial, before)
		defer end_trial(&trial)
		{
			context.logger = recording_logger(&trial)
			testkit.expect_refactoring(trial.client, title = c.title, name = c.name, diff = `
 package game

-speed := <sel|1 + 2|>
+speed := 3
`)
		}
		expect_verdict(t, &trial, c.message)
	}
}

@(private = "file")
publish_diagnostics :: proc(client: ^testkit.Client, version: int, code, wrong, message: string) {
	context.allocator = context.temp_allocator
	start := strings.index(code, wrong)
	line_start := strings.last_index_byte(code[:start], '\n') + 1
	line := u32(strings.count(code[:start], "\n"))
	column := u32(start - line_start)
	diagnostics := []lsp.Diagnostic {
		{severity = .Error, message = message, range = {{line, column}, {line, column + u32(len(wrong))}}},
	}
	body := lsp.encode_notification("textDocument/publishDiagnostics", lsp.Publish_Diagnostics_Params{testkit.uri_in(client, "main.odin"), version, diagnostics})
	testkit.receive_body(client, body)
}

@(test)
diagnostic_checks_wait_for_the_version_that_was_typed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	trial: Trial
	begin_trial(&trial, "package game\n\nscore: int = 1\n")
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		testkit.type_in_editor(trial.client, `
 package game

-score: int = 1
+score: int = "one"
`)
		after := "package game\n\nscore: int = \"one\"\n"
		publish_diagnostics(trial.client, 1, after, "score", "stale")
		publish_diagnostics(trial.client, 2, after, `"one"`, "Cannot convert \"one\" to int\nmore detail")
		testkit.expect_diagnostics(trial.client, `
package game

score: int = <error: Cannot convert|"one"|>
`)
	}
	expect_verdict(t, &trial)
}

@(test)
diagnostic_checks_show_what_was_published :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nscore: int = \"one\"\n"
	trial: Trial
	begin_trial(&trial, code)
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		publish_diagnostics(trial.client, 1, code, "score", "Unused name")
		testkit.expect_diagnostics(trial.client, "package game\n\nscore: int = <error: Cannot convert|\"one\"|>\n", timeout = 50 * time.Millisecond)
	}
	expect_verdict(t, &trial, "--- actual\npackage game\n\n<error: Unused name|score|>: int = \"one\"\n")
}

@(test)
diagnostic_checks_look_at_every_line_and_ignore_untouched_files :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nscore: int = \"one\"\n"
	trial: Trial
	begin_trial(&trial, code)
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		publish_diagnostics(trial.client, 1, code, `"one"`, "Cannot convert\nmore detail")
		testkit.expect_diagnostics(trial.client, "\n=== main.odin\npackage game\n\nscore: int = <error: more detail|\"one\"|>\n=== player.odin\npackage game\n")
	}
	expect_verdict(t, &trial)
}

@(test)
a_check_for_diagnostics_has_to_name_one :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	trial: Trial
	begin_trial(&trial, "package game\n")
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		testkit.expect_diagnostics(trial.client, "package game\n")
	}
	expect_verdict(t, &trial, "use expect_no_diagnostics")
}

@(test)
a_check_for_no_diagnostics_notices_a_late_one :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nscore: int = \"one\"\n"
	passing, failing: Trial
	begin_trial(&passing, code)
	defer end_trial(&passing)
	{
		context.logger = recording_logger(&passing)
		publish_nothing(passing.client, 1)
		testkit.expect_no_diagnostics(passing.client, code)
	}
	expect_verdict(t, &passing)

	begin_trial(&failing, code)
	defer end_trial(&failing)
	{
		context.logger = recording_logger(&failing)
		publish_nothing(failing.client, 1)
		publish_diagnostics(failing.client, 1, code, `"one"`, "Cannot convert")
		testkit.expect_no_diagnostics(failing.client, code, timeout = 50 * time.Millisecond)
	}
	expect_verdict(t, &failing, "score: int = <error: Cannot convert|\"one\"|>")
}

@(private = "file")
publish_nothing :: proc(client: ^testkit.Client, version: int) {
	params := lsp.Publish_Diagnostics_Params{testkit.uri_in(client, "main.odin"), version, {}}
	testkit.receive_body(client, lsp.encode_notification("textDocument/publishDiagnostics", params, context.temp_allocator))
}

@(test)
typing_a_diff_that_does_not_match_the_editor_fails :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	trial: Trial
	begin_trial(&trial, "package game\n")
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		testkit.type_in_editor(trial.client, "-package other\n+package game\n")
	}
	expect_verdict(t, &trial, "the editor holds different code")
}

@(private = "file")
declaration_in_runtime :: proc(ctx: ^request.Context, params: lsp.Text_Document_Position_Params) -> []lsp.Location {
	name := word_at(ctx.file.text, request.offset_at(ctx, params.position))
	path := strings.concatenate({ctx.view.settings.odin_root, "/base/runtime/core.odin"})
	file := request.file_at(ctx, path)
	start := strings.index(file.text, strings.concatenate({"\n", name, " ::"})) + 1
	locations := make([]lsp.Location, 1)
	locations[0] = request.location_of(ctx, file, start, start + len(name))
	return locations
}

@(private = "file")
LIBRARY_METHODS := []request.Method{request.method("textDocument/definition", declaration_in_runtime)}

@(private = "file")
LIBRARY_FEATURES := []request.Feature{{methods = LIBRARY_METHODS}}

@(test)
library_definitions_are_checked_by_file_and_name :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := "package game\n\nimport \"base:runtime\"\n\nInfo :: runtime.Type_<|>Info\n"
	passing, failing: Trial
	begin_trial(&passing, source, LIBRARY_FEATURES)
	defer end_trial(&passing)
	{
		context.logger = recording_logger(&passing)
		testkit.expect_definition_in_library(passing.client, source, file = "base/runtime/core.odin", name = "Type_Info")
	}
	expect_verdict(t, &passing)

	begin_trial(&failing, source, LIBRARY_FEATURES)
	defer end_trial(&failing)
	{
		context.logger = recording_logger(&failing)
		testkit.expect_definition_in_library(failing.client, source, file = "core/fmt/fmt.odin", name = "Type_Info")
	}
	expect_verdict(t, &failing, "base/runtime/core.odin: Type_Info")
}

@(private = "file")
expect_rejected :: proc(t: ^testing.T, source, message: string, check: proc(client: ^testkit.Client, source: string), loc := #caller_location) {
	trial: Trial
	begin_trial(&trial, "package game\n\nheal :: proc() { heal() }\n")
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		check(trial.client, source)
	}
	expect_verdict(t, &trial, message, loc)
}

@(test)
checks_that_expect_nothing_by_accident_are_rejected :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	unmarked := "package game\n\nheal :: proc() { he<|>al() }\n"
	expect_rejected(t, unmarked, "mark what should be found with <def|...|>, or use expect_no_definition", proc(client: ^testkit.Client, source: string) {
		testkit.expect_definition(client, source)
	})
	expect_rejected(t, unmarked, "mark what should be found with <ref|...|>, or use expect_no_references", proc(client: ^testkit.Client, source: string) {
		testkit.expect_references(client, source)
	})
	expect_rejected(t, "package game\n\n<ref|heal|> :: proc() { <def|he<|>al|>() }\n", "<ref| has no meaning here", proc(client: ^testkit.Client, source: string) {
		testkit.expect_definition(client, source)
	})
	expect_rejected(t, unmarked, "say what the hover contains, or use expect_no_hover", proc(client: ^testkit.Client, source: string) {
		testkit.expect_hover(client, source, "\n")
	})
	expect_rejected(t, unmarked, "say what is included or excluded, or use expect_no_completions", proc(client: ^testkit.Client, source: string) {
		testkit.expect_completions(client, source)
	})
}

@(test)
expecting_nothing_fails_when_something_is_found :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := "package game\n\nheal :: proc() { he<|>al() }\n"
	expect_rejected(t, source, "<def|heal|> :: proc()", proc(client: ^testkit.Client, source: string) {
		testkit.expect_no_definition(client, source)
	})
	expect_rejected(t, source, "<ref|heal|> :: proc()", proc(client: ^testkit.Client, source: string) {
		testkit.expect_no_references(client, source)
	})
	expect_rejected(t, source, "--- actual\nheal", proc(client: ^testkit.Client, source: string) {
		testkit.expect_no_hover(client, source)
	})
	expect_rejected(t, source, "clamp, health, restore", proc(client: ^testkit.Client, source: string) {
		testkit.expect_no_completions(client, source)
	})
}

@(test)
expecting_nothing_passes_where_nothing_is_found :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := "package game\n\nheal <|> :: proc() {}\n"
	trial: Trial
	begin_trial(&trial, "package game\n\nheal  :: proc() {}\n")
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		testkit.expect_no_definition(trial.client, source)
		testkit.expect_no_references(trial.client, source)
		testkit.expect_no_hover(trial.client, source)
	}
	expect_verdict(t, &trial)
}

@(test)
a_quick_fix_must_be_marked_as_one :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	trial: Trial
	begin_trial(&trial, "package game\n\nspeed := 1 + 2\n")
	defer end_trial(&trial)
	{
		context.logger = recording_logger(&trial)
		testkit.expect_quick_fix(trial.client, title = "Misfiled", diff = " package game\n \n-speed := <sel|1 + 2|>\n+speed := (1 + 2)\n")
	}
	expect_verdict(t, &trial, `"Misfiled" has the kind "" instead of "quickfix"`)
}
