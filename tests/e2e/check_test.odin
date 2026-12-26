package e2e_tests

import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
GAME :: `
=== main.odin
package main

import "co"

Game :: struct {
	is_locked: bool,
}

intro :: proc(game: ^Game) {
	game.is_locked = true
	defer game.is_locked = false
	co.wait(1)
}

main :: proc() {
	game: Game
	co.start(intro, &game, 5)
}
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
	project := testkit.open_checked_project(t, strings.concatenate({GAME, testkit.COROUTINE_LIBRARY}, context.temp_allocator), uses_binary = true)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect_value(t, answer.messages, "")
	testing.expect(t, strings.has_prefix(answer.output, "main.odin:11:2: warning: This is skipped if the coroutine is stopped while it is paused\n    main.odin:12:2: The coroutine can pause here\nmain.odin:17:"))
	testing.expect(t, strings.has_suffix(answer.output, "\n1 error and 1 warning in 3 files\n"))
	answer = testkit.run_check(project, {"co"})
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect_value(t, answer.messages, "note: 1 problem in other files is not shown.\n")
	testing.expect(t, strings.has_prefix(answer.output, "main.odin:17:2: error: "))
	testing.expect(t, strings.has_suffix(answer.output, "\n1 error in 2 files\n"))
	answer = testkit.run_check(project, {"--json", "main.odin"})
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect(t, strings.has_prefix(answer.output, `{"problems":[{"path":"main.odin","line":11,`))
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
a_check_without_a_compiler_still_finds_mistakes_with_coroutines :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		project := testkit.open_checked_project(t, strings.concatenate({GAME, testkit.COROUTINE_LIBRARY}, context.temp_allocator), uses_binary = true)
		defer testkit.close_checked_project(project)
		answer := testkit.run_check(project, nil, environment = environment_without_odin())
		testing.expect_value(t, answer.exit_code, 2)
		testing.expect(t, strings.has_prefix(answer.output, "main.odin:11:2: warning: "))
		testing.expect(t, strings.contains(answer.messages, "\nfailed: There is no compiler to check the code with"))
	}
}

@(test)
a_check_without_a_compiler_only_claims_what_it_did :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		project := testkit.open_checked_project(t, `
=== ravenls.json
{"target": "linux_amd64", "warn_about_coroutines": false, "warn_readonly_pointers": false}
=== game/game_windows.odin
package game
`, uses_binary = true)
		defer testkit.close_checked_project(project)
		answer := testkit.run_check(project, nil, environment = environment_without_odin())
		testing.expect_value(t, answer.exit_code, 2)
		testing.expectf(t, strings.has_suffix(answer.messages, "\nfailed: There is no compiler to check the code with. Put odin on the PATH, or set \"odin_root\" in ravenls.json.\n"), "the messages are\n%s", answer.messages)
	}
}
