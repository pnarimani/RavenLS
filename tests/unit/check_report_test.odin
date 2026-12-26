package unit_tests

import "../../src/check"
import "core:encoding/json"
import "core:strings"
import "core:testing"

@(private = "file")
SKIPPED :: check.Finding {
	place      = {"game/door.odin", 7, 2},
	end_line   = 7,
	end_column = 20,
	severity   = .Warning,
	message    = "This is skipped",
}

@(private = "file")
expect_text :: proc(t: ^testing.T, report: check.Report, output: string, messages := "", loc := #caller_location) {
	written, told := check.write_text(report, context.temp_allocator)
	testing.expect_value(t, written, strings.trim_prefix(output, "\n"), loc = loc)
	testing.expect_value(t, told, strings.trim_prefix(messages, "\n"), loc = loc)
}

@(test)
a_check_lists_each_problem_with_its_place :: proc(t: ^testing.T) {
	skipped := SKIPPED
	skipped.related = {{{"game/door.odin", 8, 2}, "The coroutine can pause here"}}
	expect_text(t, {findings = {{place = {"game/a.odin", 1, 1}, severity = .Error, message = "Unknown name\nDid you mean 'x'?"}, skipped, {place = {"b.odin", 3, 4}, severity = .Hint, message = "This never pauses"}}, file_count = 14}, `
game/a.odin:1:1: error: Unknown name
    Did you mean 'x'?
game/door.odin:7:2: warning: This is skipped
    game/door.odin:8:2: The coroutine can pause here
b.odin:3:4: hint: This never pauses
1 error, 1 warning and 1 hint in 14 files
`)
}

@(test)
a_check_counts_what_it_found :: proc(t: ^testing.T) {
	expect_text(t, {file_count = 1}, "No problems in 1 file\n")
	expect_text(t, {file_count = 2}, "No problems in 2 files\n")
	expect_text(t, {findings = {{place = {"a.odin", 1, 1}, severity = .Error, message = "x"}, {place = {"a.odin", 2, 1}, severity = .Error, message = "y"}}, file_count = 1}, `
a.odin:1:1: error: x
a.odin:2:1: error: y
2 errors in 1 file
`)
}

@(test)
notes_and_failures_of_a_check_are_not_mixed_with_its_problems :: proc(t: ^testing.T) {
	expect_text(t, {file_count = 2, notes = {"Something was left out."}}, "No problems in 2 files\n", "note: Something was left out.\n")
	expect_text(t, {file_count = 2, hidden_count = 1}, "No problems in 2 files\n", "note: 1 problem in other files is not shown.\n")
	expect_text(t, {file_count = 2, hidden_count = 3}, "No problems in 2 files\n", "note: 3 problems in other files are not shown.\n")
	expect_text(t, {file_count = 2, failure = "It did not work."}, "", "failed: It did not work.\n")
	expect_text(t, {findings = {SKIPPED}, file_count = 2, failure = "It did not work."}, `
game/door.odin:7:2: warning: This is skipped
1 warning in 2 files
`, "failed: It did not work.\n")
}

@(test)
the_exit_code_of_a_check_tells_problems_and_failures_apart :: proc(t: ^testing.T) {
	testing.expect_value(t, check.exit_code_of({}), 0)
	testing.expect_value(t, check.exit_code_of({findings = {{severity = .Hint}}}), 0)
	testing.expect_value(t, check.exit_code_of({findings = {{severity = .Hint}, {severity = .Warning}}}), 1)
	testing.expect_value(t, check.exit_code_of({findings = {{severity = .Error}}}), 1)
	testing.expect_value(t, check.exit_code_of({findings = {{severity = .Error}}, failure = "x"}), 2)
}

@(test)
a_check_is_also_written_as_json :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	Place :: struct {
		path:    string,
		line:    int,
		column:  int,
		message: string,
	}
	Problem :: struct {
		path:       string,
		line:       int,
		column:     int,
		end_line:   int,
		end_column: int,
		severity:   string,
		message:    string,
		related:    []Place,
	}
	Whole :: struct {
		problems: []Problem,
		files:    int,
		hidden:   int,
		notes:    []string,
		failure:  string,
	}

	skipped := SKIPPED
	skipped.message = "This is \"skipped\"\nreally"
	skipped.related = {{{"game/door.odin", 8, 2}, "The coroutine can pause here"}}
	written := check.write_json({findings = {skipped}, file_count = 3, hidden_count = 2, notes = {"a note"}, failure = "it broke"})
	read: Whole
	testing.expect_value(t, json.unmarshal_string(written, &read), nil)
	if !testing.expect_value(t, len(read.problems), 1) {
		return
	}
	problem := read.problems[0]
	testing.expect_value(t, problem.path, "game/door.odin")
	testing.expect_value(t, problem.line, 7)
	testing.expect_value(t, problem.column, 2)
	testing.expect_value(t, problem.end_line, 7)
	testing.expect_value(t, problem.end_column, 20)
	testing.expect_value(t, problem.severity, "warning")
	testing.expect_value(t, problem.message, "This is \"skipped\"\nreally")
	testing.expect_value(t, len(problem.related), 1)
	testing.expect_value(t, problem.related[0].line, 8)
	testing.expect_value(t, read.files, 3)
	testing.expect_value(t, read.hidden, 2)
	testing.expect_value(t, len(read.notes), 1)
	testing.expect_value(t, read.failure, "it broke")
	testing.expect_value(t, check.write_json({file_count = 1}), "{\"problems\":[],\"files\":1,\"hidden\":0,\"notes\":[],\"failure\":\"\"}\n")
}
