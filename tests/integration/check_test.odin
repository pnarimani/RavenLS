package integration_tests

import "../../src/workspace"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
with_library :: proc(code: string) -> string {
	return strings.concatenate({code, testkit.COROUTINE_LIBRARY}, context.temp_allocator)
}

@(private = "file")
GAME :: `
=== ravenls.json
{}
=== main.odin
package main

import "door"

main :: proc() {
	missing(door.open)
}
=== door/door.odin
package door

import "../co"

open :: proc() {
	path := make([]int, 10)
	defer delete(path)
	co.wait(1)
}
`

@(test)
a_check_finds_compiler_errors_and_mistakes_with_coroutines :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, with_library(GAME), {
		output = `
door/door.odin:7:2: warning: This is skipped if the coroutine is stopped while it is paused
    door/door.odin:8:2: The coroutine can pause here
main.odin:6:2: error: Undeclared name: missing
1 error and 1 warning in 4 files
`,
		exit_code = 1,
	})
}

@(test)
a_check_without_problems_says_so :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, `
=== game/game.odin
package game

add :: proc(a, b: int) -> int {
	return a + b
}
=== menu/menu.odin
package menu
`, {output = "No problems in 2 files\n"})
}

@(test)
hints_do_not_make_a_check_fail :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, with_library(`
=== game/game.odin
package game

import "../co"

blink :: proc() {
	count := 0
	for {
		count += 1
	}
}

begin :: proc() {
	co.start(blink)
}
`), {output = `
game/game.odin:7:2: hint: This loop never ends and never pauses, so nothing else can run
1 hint in 3 files
`})
}

@(test)
a_check_of_a_path_only_shows_problems_there :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, with_library(GAME))
	defer testkit.close_checked_project(project)
	DOOR :: `
door/door.odin:7:2: warning: This is skipped if the coroutine is stopped while it is paused
    door/door.odin:8:2: The coroutine can pause here
1 warning in 1 file
`
	MAIN :: `
main.odin:6:2: error: Undeclared name: missing
1 error in 1 file
`
	IN_MAIN :: "note: 1 problem in other files is not shown.\n"
	testkit.expect_check(project, {arguments = {"door/door.odin"}, output = DOOR, messages = IN_MAIN, exit_code = 1})
	testkit.expect_check(project, {arguments = {"door"}, output = DOOR, messages = IN_MAIN, exit_code = 1})
	testkit.expect_check(project, {arguments = {"./door/", "door/door.odin"}, output = DOOR, messages = IN_MAIN, exit_code = 1})
	testkit.expect_check(project, {arguments = {"main.odin"}, output = MAIN, exit_code = 1})
	testkit.expect_check(project, {arguments = {"co"}, output = "No problems in 2 files\n", messages = "note: 2 problems in other files are not shown.\n"})
}

@(test)
a_check_mentions_problems_it_does_not_show :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== game/game.odin
package game

x := missing
=== game/menu.odin
package game

y := 1
`)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {arguments = {"game/menu.odin"}, output = "No problems in 1 file\n", messages = "note: 1 problem in other files is not shown.\n"})
}

@(test)
a_check_works_from_any_folder_of_the_project :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, with_library(GAME))
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {folder = "door", output = `
door.odin:7:2: warning: This is skipped if the coroutine is stopped while it is paused
    door.odin:8:2: The coroutine can pause here
../main.odin:6:2: error: Undeclared name: missing
1 error and 1 warning in 4 files
`, exit_code = 1})
	testkit.expect_check(project, {folder = "door", arguments = {"../main.odin"}, output = `
../main.odin:6:2: error: Undeclared name: missing
1 error in 1 file
`, exit_code = 1})
}

@(test)
broken_code_does_not_hide_other_problems_from_a_check :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, with_library(`
=== ravenls.json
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

import "../co"

x := missing

open :: proc() {
	defer close()
	co.wait(1)
}

close :: proc() {}
`))
	defer testkit.close_checked_project(project)
	NOTE :: "note: Files with syntax errors, and code that imports them, were only partly checked. Fix those errors and check again.\n"
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect_value(t, answer.messages, NOTE)
	testing.expect(t, strings.has_prefix(answer.output, "broken/broken.odin:"))
	testing.expect(t, strings.contains(answer.output, `
other/other.odin:5:6: error: Undeclared name: missing
other/other.odin:8:2: warning: This is skipped if the coroutine is stopped while it is paused
    other/other.odin:9:2: The coroutine can pause here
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
	testkit.expect_one_check(t, with_library(`
=== ravenls.json
{"warn_about_coroutines": false, "check_flags": ["-vet", "-file"], "exclude": ["old"], "collections": {"libs": "libs"}}
=== game/game.odin
package game

import "core:fmt"
import "../co"
import "libs:tools"

open :: proc() {
	defer close()
	co.wait(tools.SECONDS)
}

close :: proc() {}
=== libs/tools/tools.odin
package tools

SECONDS :: 1
=== old/old.odin
package old

x := missing
`), {output = `
game/game.odin:3:8: error: 'fmt' declared but not used
1 error in 4 files
`, messages = "note: These check_flags in ravenls.json do not work here and are ignored: -file\n", exit_code = 1})
}

@(test)
an_excluded_folder_can_still_be_checked_by_name :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, with_library(`
=== ravenls.json
{"exclude": ["old"]}
=== old/old.odin
package old

import "../co"

open :: proc() {
	defer close()
	co.wait(1)
}

close :: proc() {}
`))
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {output = "No problems in 2 files\n"})
	testkit.expect_check(project, {arguments = {"old"}, output = `
old/old.odin:6:2: warning: This is skipped if the coroutine is stopped while it is paused
    old/old.odin:7:2: The coroutine can pause here
1 warning in 1 file
`, exit_code = 1})
}

@(test)
code_for_other_targets_is_left_out_of_a_check :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, with_library(`
=== ravenls.json
{"target": "linux_amd64"}
=== game/game_windows.odin
package game

import "../co"

open :: proc() {
	defer close()
	co.wait(1)
}
=== game/tagged.odin
#+build darwin
package game

import "../co"

shut :: proc() {
	defer close()
	co.wait(1)
}
=== game/game.odin
package game

close :: proc() {}
`))
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {output = "No problems in 3 files\n"})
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
=== a/ravenls.json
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
=== ravenls.json
{"target": 
=== game.odin
package game
`, {messages = "note: ravenls.json is not valid JSON\nfailed: Nothing was checked, because the settings of the project could not be read.\n", exit_code = 2})
}

@(test)
a_compiler_that_refuses_to_work_fails_the_check :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, with_library(`
=== ravenls.json
{"check_flags": ["-no-such-flag"]}
=== game/game.odin
package game

import "../co"

open :: proc() {
	defer close()
	co.wait(1)
}

close :: proc() {}
`))
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.exit_code, 2)
	testing.expect(t, strings.has_prefix(answer.output, "game/game.odin:6:2: warning: "))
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
=== game/ravenls.json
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
