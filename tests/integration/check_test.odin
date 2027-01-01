package integration_tests

import "../../src/workspace"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
GAME :: `
=== ravenls.json5
{}
=== main.odin
package main

import "door"

main :: proc() {
	missing(door.open)
}
=== door/door.odin
package door

import "../lock"

open :: proc() {
	lock.turn()
	lost()
}
=== lock/lock.odin
package lock

turn :: proc() {}
`

@(test)
a_check_finds_the_errors_of_the_compiler :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, GAME, {
		output = `
door/door.odin:7:2: error: Undeclared name: lost
main.odin:6:2: error: Undeclared name: missing
2 errors in 3 files
`,
		exit_code = 1,
	})
}

@(test)
a_check_of_a_path_only_shows_problems_there :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, GAME)
	defer testkit.close_checked_project(project)
	DOOR :: `
door/door.odin:7:2: error: Undeclared name: lost
1 error in 1 file
`
	MAIN :: `
main.odin:6:2: error: Undeclared name: missing
1 error in 1 file
`
	ONE_HIDDEN :: "note: 1 problem in other files is not shown.\n"
	testkit.expect_check(project, {arguments = {"door/door.odin"}, output = DOOR, messages = ONE_HIDDEN, exit_code = 1})
	testkit.expect_check(project, {arguments = {"door"}, output = DOOR, messages = ONE_HIDDEN, exit_code = 1})
	testkit.expect_check(project, {arguments = {"./door/", "door/door.odin"}, output = DOOR, messages = ONE_HIDDEN, exit_code = 1})
	testkit.expect_check(project, {arguments = {"main.odin"}, output = MAIN, messages = ONE_HIDDEN, exit_code = 1})
	testkit.expect_check(project, {arguments = {"lock"}, output = "No problems in 1 file\n", messages = "note: 2 problems in other files are not shown.\n"})
}

@(test)
a_check_works_from_any_folder_of_the_project :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, GAME)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {folder = "door", output = `
door.odin:7:2: error: Undeclared name: lost
../main.odin:6:2: error: Undeclared name: missing
2 errors in 3 files
`, exit_code = 1})
	testkit.expect_check(project, {folder = "door", arguments = {"../main.odin"}, output = `
../main.odin:6:2: error: Undeclared name: missing
1 error in 1 file
`, messages = "note: 1 problem in other files is not shown.\n", exit_code = 1})
}

@(test)
broken_code_does_not_hide_other_problems_from_a_check :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== ravenls.json5
{}
=== broken/broken.odin
package broken

half :: proc() {
	x :=
}
=== user/user.odin
package user

import "../broken"

use :: proc() {
	broken.half()
}
=== other/other.odin
package other

x := missing
`)
	defer testkit.close_checked_project(project)
	NOTE :: "note: Files with syntax errors, and code that imports them, were only partly checked. Fix those errors and check again.\n"
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect_value(t, answer.messages, NOTE)
	testing.expect(t, strings.has_prefix(answer.output, "broken/broken.odin:"))
	testing.expect(t, strings.contains(answer.output, `
other/other.odin:3:6: error: Undeclared name: missing
`))
	answer = testkit.run_check(project, {"user"})
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect_value(t, answer.messages, NOTE)
	testing.expect(t, strings.has_prefix(answer.output, "broken/broken.odin:"))
	testing.expect(t, !strings.contains(answer.output, "other/"))
}

@(test)
programs_that_share_a_folder_are_checked_one_by_one :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== scripts/build.odin
package main

main :: proc() {
	x := lost
	_ = x
}
=== scripts/clean.odin
package main

main :: proc() {
	y := gone
	_ = y
}
=== scripts/fine.odin
package main

main :: proc() {}
`)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {output = `
scripts/build.odin:4:7: error: Undeclared name: lost
scripts/clean.odin:4:7: error: Undeclared name: gone
2 errors in 3 files
`, exit_code = 1})
	testkit.expect_check(project, {arguments = {"scripts/clean.odin"}, output = `
scripts/clean.odin:4:7: error: Undeclared name: gone
1 error in 1 file
`, exit_code = 1})
	testkit.expect_check(project, {arguments = {"scripts/fine.odin"}, output = "No problems in 1 file\n"})
}

@(test)
a_check_follows_the_settings_of_the_project :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, `
=== ravenls.json5
{"check_flags": ["-vet", "-file"], "exclude": ["old"], "collections": {"libs": "libs"}}
=== game/game.odin
package game

import "core:fmt"
import "libs:tools"

SECONDS :: tools.SECONDS
=== libs/tools/tools.odin
package tools

SECONDS :: 1
=== old/old.odin
package old

x := missing
`, {output = `
game/game.odin:3:8: error: 'fmt' declared but not used
1 error in 2 files
`, messages = "note: These check_flags in ravenls.json5 do not work here and are ignored: -file\n", exit_code = 1})
}

@(test)
an_excluded_folder_can_still_be_checked_by_name :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== ravenls.json5
{"exclude": ["old"]}
=== old/old.odin
package old

x := missing
=== game/game.odin
package game
`)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {output = "No problems in 1 file\n"})
	testkit.expect_check(project, {arguments = {"old"}, output = `
old/old.odin:3:6: error: Undeclared name: missing
1 error in 1 file
`, exit_code = 1})
}

@(test)
code_for_other_targets_is_left_out_of_a_check :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== ravenls.json5
{"target": "linux_amd64"}
=== game/game_windows.odin
package game

x := missing
=== game/tagged.odin
#+build darwin
package game

y := missing
=== game/game.odin
package game
`)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {output = "No problems in 1 file\n"})
	testkit.expect_check(project, {arguments = {"game/tagged.odin"}, messages = "failed: Nothing was checked, because none of this code is built for linux_amd64.\n", exit_code = 2})
}

@(test)
a_check_that_cannot_work_fails :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== game/game.odin
package game
=== game/notes.txt
Nothing
=== empty/notes.txt
Nothing
`)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {arguments = {"--wrong"}, messages = "failed: unknown option --wrong. Try: ravenls check --help\n", exit_code = 2})
	testkit.expect_check(project, {arguments = {"gone"}, messages = "failed: gone does not exist.\n", exit_code = 2})
	testkit.expect_check(project, {arguments = {"game", "gone/gone.odin"}, messages = "failed: gone/gone.odin does not exist.\n", exit_code = 2})
	testkit.expect_check(project, {arguments = {"game/notes.txt"}, messages = "failed: game/notes.txt is not an Odin file.\n", exit_code = 2})
	testkit.expect_check(project, {arguments = {"empty"}, messages = "failed: There is no Odin code in empty.\n", exit_code = 2})
	testkit.expect_check(project, {folder = "empty", messages = "failed: There is no Odin code in this project.\n", exit_code = 2})
}

@(test)
paths_of_one_check_belong_to_one_project :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== a/ravenls.json5
{}
=== a/a.odin
package a
=== b/b.odin
package b
`)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {arguments = {"a", "b"}, messages = "failed: b is not in the same project as a. Check them one after the other.\n", exit_code = 2})
	testkit.expect_check(project, {arguments = {"a"}, output = "No problems in 1 file\n"})
}

@(test)
unreadable_settings_stop_a_check :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, `
=== ravenls.json5
{"target": 
=== game.odin
package game
`, {messages = "note: ravenls.json5 is not valid JSON5\nfailed: Nothing was checked, because the settings of the project could not be read.\n", exit_code = 2})
}

@(test)
a_compiler_that_refuses_to_work_fails_the_check :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== ravenls.json5
{"check_flags": ["-no-such-flag"]}
=== game/game.odin
package game

x := missing
`)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.exit_code, 2)
	testing.expect_value(t, answer.output, "")
	testing.expect(t, strings.has_prefix(answer.messages, "failed: The Odin compiler refused to check this code: "))
}

@(test)
a_check_can_answer_with_json :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== game.odin
package game

x := missing
`)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {arguments = {"--json"}, output = `{"problems":[{"path":"game.odin","line":3,"column":6,"end_line":3,"end_column":13,"severity":"error","message":"Undeclared name: missing","related":[]}],"files":1,"hidden":0,"notes":[],"failure":""}
`, exit_code = 1})
	testkit.expect_check(project, {arguments = {"--json", "gone"}, output = `{"problems":[],"files":0,"hidden":0,"notes":[],"failure":"gone does not exist."}
`, exit_code = 2})
}

@(test)
places_in_a_check_count_characters :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, `
=== game.odin
package game

A, B :: "äö→", missing
`, {output = `
game.odin:3:16: error: Undeclared name: missing
1 error in 1 file
`, exit_code = 1})
}

@(test)
problems_in_libraries_are_shown_with_their_whole_path :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== game/ravenls.json5
{"collections": {"libs": "../libs"}}
=== game/game.odin
package game

import "libs:tools"

x := tools.y
=== libs/tools/tools.odin
package tools

y := missing
`)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, nil, "game")
	path := workspace.canonical_path(testkit.path_in(project.directory, "libs/tools/tools.odin", context.temp_allocator), context.temp_allocator)
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect(t, strings.has_prefix(answer.output, strings.concatenate({path, ":3:6: error: Undeclared name: missing\n"}, context.temp_allocator)))
}
