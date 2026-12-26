package integration_tests

import "../testkit"
import "core:strings"
import "core:testing"

@(test)
a_wrong_use_of_a_generic_procedure_is_shown_where_it_is_used :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== lib/lib.odin
package lib

twice :: proc(x: $T) -> T {
	return x + x
}
=== a/a.odin
package a

import "../lib"

Thing :: struct {}

use :: proc() {
	lib.twice(Thing{})
}
=== b/b.odin
package b

import "../a"

run :: proc() {
	a.use()
}
`)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, {"a/a.odin"})
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect_value(t, answer.messages, "")
	testing.expect(t, strings.has_prefix(answer.output, "lib/lib.odin:4:"))
	testing.expect(t, strings.contains(answer.output, "    a/a.odin:8:2: "))
	testkit.expect_check(project, {arguments = {"b"}, output = "No problems in 1 file\n", messages = "note: 1 problem in other files is not shown.\n"})
}

@(test)
problems_in_an_excluded_dependency_are_only_counted :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== ravenls.json
{"exclude": ["libs"], "check_flags": ["-vet"]}
=== app/app.odin
package app

import "../libs/dep"

x := dep.X
=== libs/dep/dep.odin
package dep

import "core:fmt"

X :: 1
`)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {output = "No problems in 1 file\n", messages = "note: 1 problem in other files is not shown.\n"})
	testkit.expect_check(project, {arguments = {"libs"}, output = `
libs/dep/dep.odin:3:8: error: 'fmt' declared but not used
1 error in 1 file
`, exit_code = 1})
}

@(test)
a_wrong_use_of_a_library_by_an_excluded_dependency_is_only_counted :: proc(t: ^testing.T) {
	SOURCE :: `
=== libs/lib.odin
package lib

twice :: proc(x: $T) -> T {
	return x + x
}
=== game/ravenls.json
{"exclude": ["old"], "collections": {"libs": "../libs"}}
=== game/app/app.odin
package app

import "../old"

x := old.X
=== game/old/old.odin
package old

import lib "libs:."

X :: 1

Thing :: struct {}

use :: proc() {
	lib.twice(Thing{})
}
`
	project := testkit.open_checked_project(t, SOURCE)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {folder = "game", output = "No problems in 1 file\n", messages = "note: 1 problem in other files is not shown.\n"})
	answer := testkit.run_check(project, {"old"}, "game")
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect(t, strings.contains(testkit.slashed(answer.output, context.temp_allocator), "libs/lib.odin:4:"))
}

@(test)
syntax_errors_in_an_excluded_dependency_are_shown :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== ravenls.json
{"exclude": ["libs"]}
=== app/app.odin
package app

import "../libs/dep"

x := dep.X
=== libs/dep/dep.odin
package dep

X :=
`)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.exit_code, 1)
	testing.expect(t, strings.has_prefix(answer.output, "libs/dep/dep.odin:"))
}

@(test)
projects_inside_a_project_are_left_out_of_its_check :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== ravenls.json
{}
=== game/game.odin
package game
=== examples/demo/ravenls.json
{"collections": {"libs": "libs"}}
=== examples/demo/demo.odin
package demo

import "libs:tools"

x := tools.X
=== examples/demo/libs/tools/tools.odin
package tools

X :: 1
`)
	defer testkit.close_checked_project(project)
	NOTE :: "note: These folders have their own ravenls.json, so they were left out: examples/demo. Check them on their own.\n"
	testkit.expect_check(project, {output = "No problems in 1 file\n", messages = NOTE})
	testkit.expect_check(project, {arguments = {"examples/demo"}, output = "No problems in 2 files\n"})
	testkit.expect_check(project, {arguments = {"game"}, output = "No problems in 1 file\n"})
	testkit.expect_check(project, {arguments = {"examples"}, messages = "failed: All Odin code in examples belongs to projects with their own ravenls.json. Check them on their own.\n", exit_code = 2})
}

@(test)
a_folder_of_linked_files_can_be_checked_by_name :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		project := testkit.open_checked_project(t, `
=== outside.odin
package real

x := missing
=== game/ravenls.json
{}
=== game/real/other.txt
=== game/real/real.odin -> ../../outside.odin
`)
		defer testkit.close_checked_project(project)
		for arguments in ([][]string{nil, {"real"}, {"real/real.odin"}}) {
			answer := testkit.run_check(project, arguments, "game")
			testing.expect_value(t, answer.exit_code, 1)
			testing.expect_value(t, answer.messages, "")
			testing.expect(t, strings.contains(answer.output, "outside.odin:3:6: error: Undeclared name: missing\n1 error in 1 file\n"))
		}
	}
}

@(test)
problems_in_an_imported_hidden_folder_are_shown :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, `
=== game/game.odin
package game

import gen "../.gen"

x := gen.X
=== .gen/gen.odin
package gen

X := missing
`, {output = `
.gen/gen.odin:3:6: error: Undeclared name: missing
1 error in 1 file
`, exit_code = 1})
}

@(test)
naming_the_folder_of_the_project_checks_all_of_it :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== game/ravenls.json
{}
=== game/app/app.odin
package app

import "../../lib"

x := lib.X
=== lib/lib.odin
package lib

X := missing
`)
	defer testkit.close_checked_project(project)
	for arguments in ([][]string{nil, {"."}, {"app", "../game"}}) {
		answer := testkit.run_check(project, arguments, "game")
		testing.expect_value(t, answer.exit_code, 1)
		testing.expect_value(t, answer.messages, "")
		testing.expect(t, strings.contains(testkit.slashed(answer.output, context.temp_allocator), "lib/lib.odin:3:6: error: Undeclared name: missing\n"))
	}
}

@(test)
a_check_mentions_named_code_for_other_targets :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== ravenls.json
{"target": "linux_amd64"}
=== game/game.odin
package game
=== game/game_windows.odin
package game

x := missing
=== tagged/tagged.odin
#+build darwin
package tagged
`)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {
		arguments = {"game/game.odin", "game/game_windows.odin", "tagged"},
		output    = "No problems in 1 file\n",
		messages  = "note: This is not built for linux_amd64, so it was not checked: game/game_windows.odin, tagged\n",
	})
}

@(test)
a_check_of_a_path_counts_what_is_broken_in_the_code_that_imports_it :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== ravenls.json
{"exclude": ["old"]}
=== lib/lib.odin
package lib

renamed :: proc() {}
=== game/game.odin
package game

import "../lib"

run :: proc() {
	lib.original()
}
=== app/app.odin
package app

import "../game"

x := missing
y :: proc() { game.run() }
=== tools/tools.odin
package tools

x := missing
=== old/old.odin
package old

import "../lib"

x := lib.original
=== demo/ravenls.json
{}
=== demo/demo.odin
package demo

import "../lib"

x := lib.original
`)
	defer testkit.close_checked_project(project)
	for path in ([]string{"lib/lib.odin", "lib"}) {
		testkit.expect_check(project, {arguments = {path}, output = "No problems in 1 file\n", messages = "note: 2 problems in other files are not shown.\n"})
	}
	testkit.expect_check(project, {arguments = {"app"}, output = `
app/app.odin:5:6: error: Undeclared name: missing
1 error in 1 file
`, messages = "note: 1 problem in other files is not shown.\n", exit_code = 1})
}

@(test)
a_pause_in_a_named_file_shows_the_mistakes_it_causes_elsewhere :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, strings.concatenate({`
=== lib/lib.odin
package lib

import "../co"

rest :: proc() {
	co.wait(1)
}
=== lib/use.odin
package lib

near :: proc() {
	defer done()
	rest()
}

done :: proc() {}
=== game/game.odin
package game

import "../lib"

far :: proc() {
	defer done()
	lib.rest()
}

done :: proc() {}
`, testkit.COROUTINE_LIBRARY}, context.temp_allocator), {
		arguments = {"lib/lib.odin"},
		output = `
game/game.odin:6:2: warning: This is skipped if the coroutine is stopped while it is paused
    game/game.odin:7:2: The coroutine can pause here
    lib/lib.odin:6:2: 'rest' can pause here
lib/use.odin:4:2: warning: This is skipped if the coroutine is stopped while it is paused
    lib/use.odin:5:2: The coroutine can pause here
    lib/lib.odin:6:2: 'rest' can pause here
2 warnings in 1 file
`,
		exit_code = 1,
	})
}

@(test)
mistakes_that_a_named_file_did_not_cause_are_only_counted :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, strings.concatenate({`
=== lib/lib.odin
package lib

SECONDS :: 1
=== game/game.odin
package game

import "../co"
import "../lib"

open :: proc() {
	defer done()
	co.wait(lib.SECONDS)
}

done :: proc() {}
`, testkit.COROUTINE_LIBRARY}, context.temp_allocator), {
		arguments = {"lib"},
		output = "No problems in 1 file\n",
		messages = "note: 1 problem in other files is not shown.\n",
	})
}

@(test)
half_typed_code_that_imports_a_named_file_is_shown :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== lib/lib.odin
package lib

X :: 1
=== game/game.odin
package game

import "../lib"

run :: proc() {
	x := lib.X +
}
`)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, {"lib"})
	testing.expect_value(t, answer.exit_code, 1)
	testing.expectf(t, strings.has_prefix(answer.output, "game/game.odin:"), "the output is\n%s", answer.output)
	testing.expect(t, strings.has_prefix(answer.messages, "note: Files with syntax errors"))
}

@(test)
programs_that_import_a_named_file_are_checked_one_by_one :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, `
=== lib/lib.odin
package lib

renamed :: proc() {}
=== tools/one.odin
package main

import "../lib"

main :: proc() { lib.original() }
=== tools/two.odin
package main

import "../lib"

main :: proc() { lib.original() }
`, {arguments = {"lib"}, output = "No problems in 1 file\n", messages = "note: 2 problems in other files are not shown.\n"})
}
