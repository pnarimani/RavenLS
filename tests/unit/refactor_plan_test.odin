package unit_tests

import "../../src/lsp"
import "../../src/refactor"
import "../../src/request"
import "../../src/syntax"
import "../../src/usages"
import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
Planned :: struct {
	reason: string,
	text:   string,
}

@(private = "file")
plan_overlapping :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []Planned {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	code := ctx.file.text
	outer := strings.index(code, "f(1, f(2, 3))")
	inner := strings.index(code, "f(2, 3)")
	ranges := [][2][2]int {
		{{outer, outer + len("f(1, f(2, 3))")}, {inner, inner + len("f(2, 3)")}},
		{{outer, inner + 1}, {inner, inner + len("f(2, 3)")}},
		{{outer, outer + 1}, {len(code), len(code) + 40}},
		{{inner, inner + 1}, {inner + 1, outer}},
	}
	planned := make([dynamic]Planned)
	for pair in ranges {
		plan: refactor.Plan
		refactor.begin(&plan, &search)
		for range, i in pair {
			refactor.replace(&plan, ctx.file, range[0], range[1], "a" if i == 0 else "b")
		}
		text := refactor.new_text_of(&plan, ctx.file)
		append(&planned, Planned{plan.reason, text})
	}
	return planned[:]
}

@(test)
a_plan_whose_changes_overlap_is_refused_and_does_no_harm :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.features = {{methods = []request.Method{request.method("test/planOverlapping", plan_overlapping)}}}
	source := `
package game

f :: proc(a, b: int) -> int { return a }

run :: proc() {
	_ = f(1, f(2, 3))<|>
}
`
	client := connect(t, source, options)
	defer testkit.disconnect(client)
	files, _ := testkit.parse_project(source)
	testkit.open_document(client, files[0].path, files[0].source.text)
	asked := lsp.Text_Document_Params{{testkit.uri_in(client, files[0].path)}}
	planned, _ := testkit.request_result(client, "test/planOverlapping", asked, []Planned, #location())
	testing.expect_value(t, len(planned), 4)
	for plan in planned {
		testing.expect_value(t, plan.reason, "two parts of the change would overlap")
		testing.expect(t, strings.contains(plan.text, "run :: proc() {"))
	}
}

@(private = "file")
anchor_in_closed_file :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []bool {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	other, _ := strings.replace(ctx.file.path, "main.odin", "other.odin", 1)
	file := usages.file_at(&search, other)
	answers := make([dynamic]bool)
	if file != nil {
		path := syntax.path_at(file, strings.index(file.text, "total()"))
		anchor, reason := refactor.anchor_of(path, len(path) - 1)
		append(&answers, anchor.is_file_level, reason != "")
	}
	return answers[:]
}

@(test)
code_in_a_file_that_is_not_open_is_inside_its_procedure :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.features = {{methods = []request.Method{request.method("test/anchorInClosedFile", anchor_in_closed_file)}}}
	source := `
=== main.odin
package game

total :: proc() -> int { return 1 }<|>
=== other.odin
package game

run :: proc() {
	_ = total()
}
`
	client := connect(t, source, options)
	defer testkit.disconnect(client)
	files, _ := testkit.parse_project(source)
	testkit.open_document(client, files[0].path, files[0].source.text)
	asked := lsp.Text_Document_Params{{testkit.uri_in(client, files[0].path)}}
	answers, _ := testkit.request_result(client, "test/anchorInClosedFile", asked, []bool, #location())
	testing.expect_value(t, len(answers), 2)
	if len(answers) == 2 {
		testing.expect_value(t, answers[0], false)
		testing.expect_value(t, answers[1], false)
	}
}

@(private = "file")
check_changes :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []string {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	code := ctx.file.text
	outer := strings.index(code, "x := 1")
	inner := strings.index(code, "x := 2")
	argument := strings.index(code, "0)")
	reasons := make([dynamic]string)
	for change in 0 ..< 3 {
		plan: refactor.Plan
		refactor.begin(&plan, &search)
		switch change {
		case 0:
			text := refactor.begin_text(&plan, ctx.file, argument, argument + 1)
			refactor.copy_code(&text, ctx.file, outer, outer + 1)
			refactor.finish_text(&text)
		case 1:
			refactor.replace(&plan, ctx.file, inner, inner + len("x := 2"), "")
			append(&plan.watched, "x")
		case 2:
			refactor.replace(&plan, ctx.file, argument, argument + 1, "(")
		}
		refactor.check(&plan)
		append(&reasons, plan.reason)
	}
	return reasons[:]
}

@(test)
a_plan_is_refused_when_its_result_would_mean_something_else :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.features = {{methods = []request.Method{request.method("test/checkChanges", check_changes)}}}
	source := `
package game

use :: proc(value: int) {}

run :: proc() {
	x := 1
	{
		x := 2
		use(x)
		use(0)
	}
}<|>
`
	client := connect(t, source, options)
	defer testkit.disconnect(client)
	files, _ := testkit.parse_project(source)
	testkit.open_document(client, files[0].path, files[0].source.text)
	asked := lsp.Text_Document_Params{{testkit.uri_in(client, files[0].path)}}
	reasons, _ := testkit.request_result(client, "test/checkChanges", asked, []string, #location())
	testing.expect_value(t, len(reasons), 3)
	if len(reasons) == 3 {
		testing.expectf(t, strings.contains(reasons[0], "would mean something else"), "copied name: %q", reasons[0])
		testing.expectf(t, strings.contains(reasons[1], "would mean something else"), "watched word: %q", reasons[1])
		testing.expectf(t, strings.contains(reasons[2], "syntax error"), "syntax: %q", reasons[2])
	}
}

@(test)
a_code_action_is_not_resolved_for_a_file_that_changed_since :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.features = {{code_actions = {offer = offer_late, resolve = resolve_late}}}
	source := `
package game

run :: proc() {}<|>
`
	client := connect(t, source, options)
	defer testkit.disconnect(client)
	files, _ := testkit.parse_project(source)
	testkit.open_document(client, files[0].path, files[0].source.text)
	asked := lsp.Code_Action_Params{text_document = {testkit.uri_in(client, files[0].path)}}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", asked, []lsp.Code_Action, #location())
	if !testing.expect_value(t, len(actions), 1) {
		return
	}
	testkit.change_document(client, files[0].path, "package game\n")
	answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "codeAction/resolve", actions[0]))
	testing.expect_value(t, testkit.error_code_of(answer), lsp.Error_Code.Content_Modified)
}

@(test)
a_code_action_is_not_resolved_for_a_reopened_file_with_other_text_at_the_same_version :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.features = {{code_actions = {offer = offer_late, resolve = resolve_late}}}
	source := `
package game

run :: proc() {}<|>
`
	client := connect(t, source, options)
	defer testkit.disconnect(client)
	files, _ := testkit.parse_project(source)
	testkit.open_document(client, files[0].path, files[0].source.text)
	asked := lsp.Code_Action_Params{text_document = {testkit.uri_in(client, files[0].path)}}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", asked, []lsp.Code_Action, #location())
	if !testing.expect_value(t, len(actions), 1) {
		return
	}
	testkit.close_document(client, files[0].path)
	testkit.open_document(client, files[0].path, "package game\n")
	answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "codeAction/resolve", actions[0]))
	testing.expect_value(t, testkit.error_code_of(answer), lsp.Error_Code.Content_Modified)
}

@(private = "file")
offer_late :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	actions := make([]lsp.Code_Action, 1)
	actions[0] = {title = "later", data = refactor.data_of(ctx, "test", 0, 1)}
	return actions
}

@(private = "file")
resolve_late :: proc(ctx: ^request.Context, action: lsp.Code_Action) -> lsp.Code_Action {
	if _, is_current := refactor.read_data(ctx, action.data); !is_current {
		request.fail(ctx, .Content_Modified, "the file changed since this action was offered")
	}
	return action
}

@(private = "file")
rename_across_a_rewrite :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> lsp.Workspace_Edit {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	path, _ := os.join_path({os.dir(ctx.file.path), "other.odin"}, context.allocator)
	file := usages.file_at(&search, path)
	start := strings.index(file.text, "total")
	plan: refactor.Plan
	refactor.begin(&plan, &search)
	refactor.replace(&plan, file, start, start + len("total"), "sum")
	usages.release_packages(&search)
	_ = os.write_entire_file(path, "package game\n\n\n\nx :: 1\n")
	if reread := usages.file_at(&search, path); reread == nil || !strings.contains(reread.text, "total ::") {
		request.fail(ctx, .Internal_Error, "a planned file was read again with other text")
		return {}
	}
	return refactor.workspace_edit(ctx, &plan)
}

@(test)
a_rename_is_refused_when_a_file_changed_after_it_was_planned :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.features = {{methods = []request.Method{request.method("test/renameAcrossARewrite", rename_across_a_rewrite)}}}
	source := `
=== main.odin
package game

run :: proc() {
	_ = total()
}<|>
=== other.odin
package game

total :: proc() -> int { return 1 }
`
	client := connect(t, source, options)
	defer testkit.disconnect(client)
	files, _ := testkit.parse_project(source)
	testkit.open_document(client, files[0].path, files[0].source.text)
	id := testkit.send_request(client, "test/renameAcrossARewrite", lsp.Text_Document_Params{{testkit.uri_in(client, files[0].path)}})
	answer, answered := testkit.wait_for_answer(client, id)
	testing.expect(t, answered)
	testing.expectf(t, strings.contains(answer.error, "a file changed while the rename was prepared"), "answered %q %q", answer.result, answer.error)
}
