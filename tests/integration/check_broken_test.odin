package integration_tests

import "../testkit"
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
	testing.expect(t, strings.contains(answer.output, "libs/bad/bad.odin:"))
	testing.expect(t, strings.contains(answer.output, "two/two.odin:3:6: error: Undeclared name: missing\n"))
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
		testing.expect(t, strings.contains(answer.output, "two/two.odin:3:6: error: Undeclared name: missing\n"))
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
