package integration_tests

import "../../src/services/checking"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
MISTAKES :: `
=== main.odin
package game

slices :: proc(s: []int) {
	#unroll for x in <error: Cannot iterate over|s|> {
		_ = x
	}
}

zero :: proc(a: [4]int) {
	#unroll(<error: constant integer >= 1|0|>) for x in a {
		_ = x
	}
}

variable :: proc(a: [4]int, n: int) {
	#unroll(<error: Expected a constant integer|n|>) for x in a {
		_ = x
	}
}

text :: proc() {
	#<error: does not support strings|unroll|>(2) for x in "abc" {
		_ = x
	}
}

maps :: proc(m: map[int]int) {
	#unroll(2) for k in <error: Cannot iterate over|m|> {
		_ = k
	}
}

parts :: proc() {
	#unroll(<error: can only be applied to a 'for in' statement|4|>) for i := 0; i < 4; i += 1 {}
}

tail_value :: proc(a: [4]int) {
	#unroll(2, tail = .<error: Undeclared name|Nope|>) for x in a {
		_ = x
	}
}

tail_alone :: proc(a: [4]int) {
	#unroll(<error: needs an unroll count|tail = .Loop|>) for x in a {
		_ = x
	}
}

named :: proc(a: [4]int) {
	#unroll(2, <error: Unknown #unroll argument|foo|> = 1) for x in a {
		_ = x
	}
}

length :: proc(a: [5]int) {
	#unroll(4, <error: multiple of 4|tail = .None|>) for x in a {
		_ = x
	}
}

initial :: proc(a: [4]int) {
	#unroll for <error: does not support an init statement|y := 0|>; x in a {
		_ = x + y
	}
}

lanes :: proc(a: [4]int) {
	#unroll for x, i, <error: needs an unroll count|lane|> in a {
		_, _, _ = x, i, lane
	}
}
`

@(private = "file")
open_checked :: proc(t: ^testing.T, source: string) -> ^testkit.Client {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(source)
	testing.expect_value(t, problem, "")
	options := testkit.default_options()
	options.services = {checking.SERVICE}
	return testkit.start_in_process_server(t, files, options)
}

@(test)
an_unroll_is_completed_from_the_whole_package :: proc(t: ^testing.T) {
	OTHER :: "=== lanes.odin\npackage game\n\nLANES :: 4\nTOO_MANY :: LANES * 1000\nweights: [LANES]f32\nby_name: map[string]int\n=== main.odin\npackage game\n\n"
	testkit.expect_completions(t, OTHER + "main :: proc() {\n\t#unroll(<|>\n", {"LANES"}, {"TOO_MANY", "weights", "tail"})
	testkit.expect_completions(t, OTHER + "main :: proc() {\n\t#unroll for x in <|>\n", {"weights", "LANES"}, {"by_name"})
	testkit.expect_completions(t, OTHER + "main :: proc() {\n\touter: #unroll(LANES) <|>\n", {"for"}, {"if", "weights"})
}

@(test)
every_mistake_with_an_unroll_reaches_the_editor_once :: proc(t: ^testing.T) {
	client := open_checked(t, MISTAKES)
	defer testkit.disconnect(client)
	testkit.expect_diagnostics(client, MISTAKES)
	testkit.expect_diagnostics_throughout(client, MISTAKES)
}

@(test)
unrolls_that_do_not_parse_reach_the_editor_once :: proc(t: ^testing.T) {
	sources := []string {
		"=== main.odin\npackage game\n\nmain :: proc() {\n\t#<error: without a count|unroll|> for i := 0; i < 4; i += 1 {}\n}\n",
		"=== main.odin\npackage game\n\nmain :: proc(a: [4]int) {\n\t#unroll(<error: at least 1 argument|)|> for x in a {\n\t\t_ = x\n\t}\n}\n",
		"=== main.odin\npackage game\n\nmain :: proc() {\n\t#unroll <error: expected 'for'|if|> true {}\n}\n",
	}
	for source in sources {
		client := open_checked(t, source)
		testkit.expect_diagnostics(client, source)
		testkit.expect_diagnostics_throughout(client, source)
		testkit.disconnect(client)
	}
}

@(test)
every_mistake_with_an_unroll_is_listed_once_by_the_check :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, MISTAKES)
	defer testkit.close_checked_project(project)
	mistakes := []string {
		"main.odin:4:19: error: Cannot iterate over 's'",
		"main.odin:10:10: error: Expected a constant integer >= 1 for #unroll, got 0",
		"main.odin:16:10: error: Expected a constant integer for #unroll, got 'n'",
		"main.odin:22:3: error: #unroll(2) does not support strings",
		"main.odin:28:22: error: Cannot iterate over 'm'",
		"main.odin:34:10: error: #unroll(4) can only be applied",
		"main.odin:38:21: error: Undeclared name 'Nope'",
		"main.odin:44:10: error: 'tail' needs an unroll count",
		"main.odin:50:13: error: Unknown #unroll argument 'foo'",
		"main.odin:56:13: error: #unroll(4, tail=.None) needs a count that is a multiple of 4",
		"main.odin:62:14: error: '#unroll for' does not support an init statement",
		"main.odin:68:20: error: A third value, the lane",
	}
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.exit_code, 1)
	for mistake in mistakes {
		testing.expectf(t, strings.count(answer.output, mistake) == 1, "%q is not listed once in\n%s", mistake, answer.output)
	}
	testing.expectf(t, strings.has_suffix(answer.output, "\n12 errors in 1 file\n"), "more is listed than the mistakes in\n%s", answer.output)
}
