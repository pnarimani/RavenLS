package unit_tests

import "../../src/lsp"
import "../../src/refactor"
import "../../src/request"
import "../../src/syntax"
import "../../src/usages"
import "../testkit"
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
ask_parentheses :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []bool {
	code := ctx.file.text
	at :: proc(ctx: ^request.Context, marked: string) -> int {
		return strings.index(ctx.file.text, marked)
	}
	value := syntax.path_at(ctx.file, at(ctx, "-b"))
	negated := value[len(value) - 1]
	after_minus := syntax.path_at(ctx.file, at(ctx, "a\n"))
	after_blank := syntax.path_at(ctx.file, at(ctx, "c\n"))
	answers := make([dynamic]bool)
	append(&answers, refactor.needs_parentheses(code, after_minus, negated))
	append(&answers, refactor.needs_parentheses(code, after_blank, negated))
	append(&answers, refactor.needs_parentheses("-c", after_minus, negated))
	return answers[:]
}

@(test)
parentheses_do_not_depend_on_where_the_value_comes_from :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.features = {{methods = []request.Method{request.method("test/askParentheses", ask_parentheses)}}}
	source := `
package game

run :: proc(a, b, c: int) {
	_ = -b
	_ = -a
	_ = c
}<|>
`
	client := connect(t, source, options)
	defer testkit.disconnect(client)
	files, _ := testkit.parse_project(source)
	testkit.open_document(client, files[0].path, files[0].source.text)
	asked := lsp.Text_Document_Params{{testkit.uri_in(client, files[0].path)}}
	answers, _ := testkit.request_result(client, "test/askParentheses", asked, []bool, #location())
	testing.expect_value(t, len(answers), 3)
	if len(answers) == 3 {
		testing.expect_value(t, answers[0], true)
		testing.expect_value(t, answers[1], false)
		testing.expect_value(t, answers[2], false)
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
