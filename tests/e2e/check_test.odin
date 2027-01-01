package e2e_tests

import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
GAME :: `
=== main.odin
package main

import "door"

main :: proc() {
	door.open()
	missing()
}
=== door/door.odin
package door

open :: proc() {}
`

@(private = "file")
environment_without_odin :: proc() -> []string {
	environment := make([dynamic]string, context.temp_allocator)
	inherited, _ := os.environ(context.temp_allocator)
	for variable in inherited {
		if !strings.has_prefix(variable, "PATH=") && !strings.has_prefix(variable, "ODIN_ROOT=") {
			append(&environment, variable)
		}
	}
	append(&environment, "PATH=/usr/bin:/bin")
	return environment[:]
}

@(test)
the_program_checks_a_project_and_exits :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, GAME, uses_binary = true)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect_value(t, answer.messages, "")
	testing.expect_value(t, answer.output, "main.odin:7:2: error: Undeclared name: missing\n1 error in 2 files\n")
	answer = testkit.run_check(project, {"door"})
	testing.expect_value(t, answer.exit_code, 0)
	testing.expect_value(t, answer.messages, "note: 1 problem in other files is not shown.\n")
	testing.expect_value(t, answer.output, "No problems in 1 file\n")
	answer = testkit.run_check(project, {"--json", "main.odin"})
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect(t, strings.has_prefix(answer.output, `{"problems":[{"path":"main.odin","line":7,`))
	answer = testkit.run_check(project, {"gone"})
	testing.expect_value(t, answer.exit_code, 2)
	testing.expect_value(t, answer.messages, "failed: gone does not exist.\n")
}

@(test)
the_program_explains_its_check :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, GAME, uses_binary = true)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, {"--help"})
	testing.expect_value(t, answer.exit_code, 0)
	testing.expect(t, strings.contains(answer.output, "ravenls check"))
}

@(test)
a_check_without_a_compiler_only_claims_what_it_did :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		project := testkit.open_checked_project(t, `
=== ravenls.json5
{"target": "linux_amd64"}
=== game/game_windows.odin
package game
`, uses_binary = true)
		defer testkit.close_checked_project(project)
		answer := testkit.run_check(project, nil, environment = environment_without_odin())
		testing.expect_value(t, answer.exit_code, 2)
		testing.expectf(t, strings.has_suffix(answer.messages, "\nfailed: There is no compiler to check the code with. Put odin on the PATH, or set \"odin_root\" in ravenls.json5.\n"), "the messages are\n%s", answer.messages)
	}
}
