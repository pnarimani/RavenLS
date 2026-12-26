package integration_tests

import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"

@(test)
a_syntax_error_in_one_program_does_not_hide_the_others_in_its_folder :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== scripts/a.odin
package main

main :: proc() {
	x := lost
	_ = x
}
=== scripts/b.odin
package main

main :: proc() {
	x :=
}
=== scripts/c.odin
package main

main :: proc() {}
`)
	defer testkit.close_checked_project(project)
	LOST :: "scripts/a.odin:4:7: error: Undeclared name: lost\n"
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect(t, strings.contains(answer.output, LOST))
	testing.expect(t, strings.contains(answer.output, "scripts/b.odin:"))
	testkit.expect_check(project, {arguments = {"scripts/a.odin"}, output = LOST + "1 error in 1 file\n", exit_code = 1})
	testkit.expect_check(project, {arguments = {"scripts/c.odin"}, output = "No problems in 1 file\n"})
}

@(test)
a_syntax_error_in_a_library_only_hides_the_code_that_imports_it :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== game/ravenls.json
{"collections": {"libs": "../libs"}}
=== game/one/one.odin
package one

import "libs:outer"

x := outer.X
=== game/two/two.odin
package two

y := missing
=== libs/outer/outer.odin
package outer

import "../bad"

X :: bad.X
=== libs/bad/bad.odin
package bad

X :=
`)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, nil, "game")
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect(t, strings.contains(testkit.slashed(answer.output, context.temp_allocator), "libs/bad/bad.odin:"))
	testing.expect(t, strings.contains(testkit.slashed(answer.output, context.temp_allocator), "two/two.odin:3:6: error: Undeclared name: missing\n"))
}

@(test)
a_syntax_error_in_a_linked_file_does_not_hide_other_packages :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		project := testkit.open_checked_project(t, `
=== outside/broken.odin
package linked

x :=
=== game/ravenls.json
{}
=== game/linked/own.odin
package linked
=== game/linked/broken.odin -> ../../outside/broken.odin
=== game/two/two.odin
package two

y := missing
`)
		defer testkit.close_checked_project(project)
		answer := testkit.run_check(project, nil, "game")
		testing.expect_value(t, answer.exit_code, 1)
		testing.expect(t, strings.contains(answer.output, "outside/broken.odin:"))
		testing.expect(t, strings.contains(testkit.slashed(answer.output, context.temp_allocator), "two/two.odin:3:6: error: Undeclared name: missing\n"))
	}
}

@(private = "file")
PACKAGE_WITH_HELPER :: `
=== game/game.odin
package game

start :: proc() {
	_ = make_player()
}
=== game/player.odin
package game

make_player :: proc() -> int {
	return 1
}
`

@(test)
a_mistyped_package_name_is_shown :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, PACKAGE_WITH_HELPER + `
=== game/wrong.odin
package gmae

x := 1
`)
	defer testkit.close_checked_project(project)
	for arguments in ([][]string{nil, {"game/wrong.odin"}}) {
		answer := testkit.run_check(project, arguments)
		testing.expect_value(t, answer.exit_code, 1)
		testing.expect(t, strings.contains(answer.output, "Different package name"))
		testing.expect(t, strings.contains(answer.output, "'gmae'"))
		testing.expect(t, !strings.contains(answer.output, "Undeclared name"))
	}
}

@(test)
a_check_says_that_it_took_files_for_separate_programs :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, PACKAGE_WITH_HELPER + `
=== game/a.odin
package game

main :: proc() {}
=== game/b.odin
package game

main :: proc() {}
`)
	defer testkit.close_checked_project(project)
	NOTE :: "note: The files in game were checked one by one, because main is declared in a.odin and b.odin. If they belong together, keep only one main.\n"
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.messages, NOTE)
	testkit.expect_check(project, {arguments = {"game/b.odin"}, output = "No problems in 1 file\n", messages = NOTE})
}

@(test)
one_program_next_to_a_package_does_not_split_it :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, PACKAGE_WITH_HELPER + `
=== game/main.odin
package game

main :: proc() {
	start()
}
`, {output = "No problems in 3 files\n"})
}

@(test)
a_mistyped_name_of_the_file_with_main_is_shown :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, PACKAGE_WITH_HELPER + `
=== game/main.odin
package gaem

main :: proc() {
	start()
}
`)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect_value(t, answer.messages, "note: Files with syntax errors, and code that imports them, were only partly checked. Fix those errors and check again.\n")
	testing.expect(t, strings.contains(answer.output, "Different package name"))
	testing.expect(t, !strings.contains(answer.output, "Undeclared name"))
}

@(private = "file")
open_project_with_constants :: proc(t: ^testing.T, limit: int) -> testkit.Checked_Project {
	return testkit.open_checked_project(t, fmt.tprintf(`
=== ravenls.json
{{"check_flags": ["-max-error-count:%d"]}}
=== game/a.odin
package game

A :: missing_a
B :: missing_b
C :: missing_c
D :: missing_d
E :: missing_e
F :: missing_f
=== game/z.odin
package game
`, limit))
}

@(test)
a_list_that_the_compiler_may_have_cut_is_noted :: proc(t: ^testing.T) {
	project := open_project_with_constants(t, 6)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect_value(t, answer.messages, "note: The compiler stops after 6 errors, so there may be more.\n")
}

@(test)
a_file_is_not_called_correct_if_the_compiler_may_have_stopped_before_it :: proc(t: ^testing.T) {
	project := open_project_with_constants(t, 6)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, {"game/z.odin"})
	testing.expect_value(t, answer.exit_code, 2)
	_, _, rest := strings.partition(answer.messages, " problems in other files are not shown.\n")
	testing.expect_value(t, rest, "failed: The compiler stopped after too many errors in other files, so this is incomplete. Fix them first or raise -max-error-count in ravenls.json.\n")
}

@(test)
a_complete_list_of_errors_is_not_called_incomplete :: proc(t: ^testing.T) {
	project := open_project_with_constants(t, 100)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, {"game/z.odin"})
	testing.expect_value(t, answer.exit_code, 0)
	testing.expect_value(t, answer.output, "No problems in 1 file\n")
	testing.expect(t, !strings.contains(answer.messages, "may be more"))
}

@(test)
a_file_that_cannot_be_read_is_named :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, PACKAGE_WITH_HELPER)
	defer testkit.close_checked_project(project)
	path := testkit.path_in(project.directory, "game/player.odin", context.temp_allocator)
	lock, lock_error := testkit.make_unreadable(path)
	testing.expect_value(t, lock_error, nil)
	defer testkit.make_readable(lock)
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.exit_code, 2)
	testing.expect(t, strings.contains(answer.messages, "failed: These files could not be read, so this is incomplete: game/player.odin\n"))
}

@(test)
a_named_file_that_cannot_be_read_is_not_blamed_on_the_target :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, PACKAGE_WITH_HELPER)
	defer testkit.close_checked_project(project)
	path := testkit.path_in(project.directory, "game/player.odin", context.temp_allocator)
	lock, lock_error := testkit.make_unreadable(path)
	testing.expect_value(t, lock_error, nil)
	defer testkit.make_readable(lock)
	answer := testkit.run_check(project, {"game/player.odin"})
	testing.expect_value(t, answer.exit_code, 2)
	testing.expectf(t, strings.has_suffix(answer.messages, "failed: These files could not be read, so this is incomplete: game/player.odin\n"), "the messages are\n%s", answer.messages)
}

@(test)
a_failed_check_only_mentions_what_was_looked_for :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		TOO_OLD :: "failed: This Odin compiler is too old to report its errors"
		Looked_For :: struct {
			coroutines, pointers: bool,
			searched:             string,
		}
		cases := []Looked_For {
			{true, true, ", so only mistakes with coroutines and read-only pointer parameters were looked for"},
			{true, false, ", so only mistakes with coroutines were looked for"},
			{false, true, ", so only read-only pointer parameters were looked for"},
			{false, false, ""},
		}
		for looked in cases {
			project := testkit.open_checked_project(t, fmt.tprintf("\n=== game/ravenls.json\n{{\"odin_root\": \"../compiler\", \"warn_about_coroutines\": %v, \"warn_readonly_pointers\": %v}}\n=== game/game.odin\npackage game\n", looked.coroutines, looked.pointers))
			defer testkit.close_checked_project(project)
			testkit.create_compiler(project.directory, "exit 0")
			answer := testkit.run_check(project, nil, "game")
			testing.expect_value(t, answer.exit_code, 2)
			testing.expect_value(t, answer.messages, fmt.tprintf("%s%s. Please update Odin.\n", TOO_OLD, looked.searched))
		}
	}
}
