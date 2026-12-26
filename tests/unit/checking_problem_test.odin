package unit_tests

import "../../src/lsp"
import "../../src/compiler"
import "../../src/services/checking"
import "../testkit"
import "core:testing"

SEVERITY_LABELS := [lsp.Diagnostic_Severity]string {
	.Error       = "error",
	.Warning     = "warning",
	.Information = "info",
	.Hint        = "hint",
}

marked_problems :: proc(source: testkit.Marked_Source) -> [dynamic]compiler.Problem {
	problems := make([dynamic]compiler.Problem)
	for range in source.ranges {
		severity: lsp.Diagnostic_Severity
		for label, candidate in SEVERITY_LABELS {
			if label == range.label {
				severity = candidate
			}
		}
		append(&problems, compiler.Problem{start = range.start, end = range.end, severity = severity, message = range.message})
	}
	return problems
}

render_problems :: proc(code: string, problems: []compiler.Problem) -> string {
	ranges := make([]testkit.Marked_Range, len(problems))
	for problem, i in problems {
		ranges[i] = {SEVERITY_LABELS[problem.severity], problem.message, problem.start, problem.end}
	}
	return testkit.render_markers({text = code, ranges = ranges})
}

@(private = "file")
expect_carried_over :: proc(t: ^testing.T, diff: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	change, malformed := testkit.parse_diff(diff)
	testing.expect_value(t, malformed, "", loc = loc)
	before, after := change.before[0].source, change.after[0].source
	problems := marked_problems(before)
	checking.carry_over(&problems, before.text, after.text)
	testing.expect_value(t, render_problems(after.text, problems[:]), testkit.render_markers(after), loc = loc)
}

@(test)
problems_move_with_the_code_around_an_edit :: proc(t: ^testing.T) {
	expect_carried_over(t, `
 package game

 score: int = <error: Cannot convert|"one"|>
-heal :: proc() {}
+heal :: proc() {
+	return
+}
 speed: int = <warning: Cannot convert|"two"|>
`)
}

@(test)
a_problem_in_the_edited_code_disappears :: proc(t: ^testing.T) {
	expect_carried_over(t, `
 package game

-score: int = <error: Cannot convert|"one"|>
+score: int = "other"
 speed: int = <error: Cannot convert|"two"|>
`)
}

@(test)
typing_at_the_edge_of_a_problem_removes_it :: proc(t: ^testing.T) {
	expect_carried_over(t, `
 package game

-a := <error: Undeclared name|ss|>
+a := sss
`)
	expect_carried_over(t, `
 package game

-a := <error: Undeclared name|ss|>
+a := s
`)
}

@(test)
problems_stay_when_nothing_changed :: proc(t: ^testing.T) {
	expect_carried_over(t, ` a := <error: Undeclared name|b|>`)
}

@(test)
problems_move_by_the_bytes_of_a_long_file :: proc(t: ^testing.T) {
	expect_carried_over(t, `
 package game

 first := "a line that is longer than one machine word"
-größe := 1
+größen := 1
 last := "another line that is longer than one machine word"
 speed: int = <error: Cannot convert|"zwölf"|>
`)
}

@(test)
a_new_line_next_to_a_problem_leaves_it_alone :: proc(t: ^testing.T) {
	expect_carried_over(t, `
 package game
+
 <error: Undeclared name|ss|>()
`)
	expect_carried_over(t, `
 package game
-<error: Undeclared name|ss|>()
+<error: Undeclared name|ss|> ()
`)
}

@(test)
problems_between_the_places_of_one_edit_stay :: proc(t: ^testing.T) {
	expect_carried_over(t, `
 package game

-name := "a"
+title := "a"
 score: int = <error: Cannot convert|"one"|>
-name = "b"
+title = "b"
`)
}

@(test)
problems_stay_while_their_lines_are_indented_and_wrapped :: proc(t: ^testing.T) {
	expect_carried_over(t, `
 package game

 run :: proc() {
-	x: int = <error: Cannot convert|"one"|>
-	missing := <error: Undeclared name|nothing|>
+	if true {
+		x: int = <error: Cannot convert|"one"|>
+		missing := <error: Undeclared name|nothing|>
+	}
 }
`)
}

@(test)
problems_stay_while_their_lines_are_unwrapped :: proc(t: ^testing.T) {
	expect_carried_over(t, `
 package game

 run :: proc() {
-	if true {
-		x: int = <error: Cannot convert|"one"|>
-		<warning: Undeclared name|missing|>()
-	}
+	x: int = <error: Cannot convert|"one"|>
+	<warning: Undeclared name|missing|>()
 }
`)
}
