package integration_tests

import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"

@(test)
mistakes_are_found_with_a_coroutine_library_in_an_excluded_folder :: proc(t: ^testing.T) {
	library, _ := strings.replace_all(testkit.COROUTINE_LIBRARY, "=== co/", "=== libs/co/", context.temp_allocator)
	testkit.expect_one_check(t, strings.concatenate({`
=== ravenls.json
{"exclude": ["libs"]}
=== game/game.odin
package game

import "../libs/between"

open :: proc() {
	defer close()
	between.rest()
}

close :: proc() {}
=== libs/between/between.odin
package between

import "../co"

rest :: proc() {
	defer done()
	co.wait(1)
}

done :: proc() {}
`, library}, context.temp_allocator), {output = `
game/game.odin:6:2: warning: This is skipped if the coroutine is stopped while it is paused
    game/game.odin:7:2: The coroutine can pause here
    libs/between/between.odin:7:2: 'rest' can pause here
1 warning in 1 file
`, exit_code = 1})
}

@(test)
programs_that_share_a_folder_do_not_mix_up_their_procedures :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, strings.concatenate({`
=== scripts/a.odin
package main

import "../co"

helper :: proc() {
	co.wait(1)
}

main :: proc() {
	co.start(helper)
}
=== scripts/b.odin
package main

import "../co"

helper :: proc() {}

run :: proc() {
	defer done()
	helper()
}

done :: proc() {}

main :: proc() {
	co.start(run)
}
=== scripts/c.odin
package main

import "../co"

helper :: proc() {
	co.wait(2)
}

run :: proc() {
	defer done()
	helper()
}

done :: proc() {}

main :: proc() {
	co.start(run)
}
`, testkit.COROUTINE_LIBRARY}, context.temp_allocator))
	defer testkit.close_checked_project(project)
	WARNING :: `
scripts/c.odin:10:2: warning: This is skipped if the coroutine is stopped while it is paused
    scripts/c.odin:11:2: The coroutine can pause here
    scripts/c.odin:6:2: 'helper' can pause here
`
	testkit.expect_check(project, {arguments = {"scripts/b.odin"}, output = "No problems in 1 file\n"})
	testkit.expect_check(project, {arguments = {"scripts/c.odin"}, output = WARNING + "1 warning in 1 file\n", exit_code = 1})
	testkit.expect_check(project, {output = WARNING + "1 warning in 5 files\n", exit_code = 1})
}

@(private = "file")
open_large_package :: proc(t: ^testing.T, step_limit: int) -> testkit.Checked_Project {
	source := strings.builder_make(context.temp_allocator)
	for i in 0 ..< LARGE_PACKAGE_FILES {
		fmt.sbprintf(&source, "\n=== game/file_%d.odin\npackage game\n\nimport \"../co\"\n\nrun_%d :: proc() {{\n\tpath := make([]int, 10)\n\tdefer delete(path)\n\tco.wait(1)\n}}", i, i)
	}
	strings.write_string(&source, "\n")
	strings.write_string(&source, testkit.COROUTINE_LIBRARY)
	project := testkit.open_checked_project(t, strings.to_string(source))
	project.step_limit = step_limit
	return project
}

@(private = "file")
LARGE_PACKAGE_FILES :: 40

@(test)
every_file_of_a_large_package_is_searched_for_mistakes :: proc(t: ^testing.T) {
	project := open_large_package(t, 1000)
	defer testkit.close_checked_project(project)
	answer := testkit.run_check(project, nil)
	testing.expect_value(t, answer.messages, "")
	testing.expect_value(t, strings.count(answer.output, "warning: "), LARGE_PACKAGE_FILES)
}

@(test)
a_search_for_mistakes_that_is_cut_off_says_so :: proc(t: ^testing.T) {
	project := open_large_package(t, 1)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {arguments = {"game/file_3.odin"}, output = "No problems in 1 file\n", messages = "note: game/file_3.odin is too complex to find every mistake with coroutines in it.\nnote: 39 other files are too complex to find every mistake with coroutines in them.\n"})
}

@(test)
programs_next_to_files_without_main_do_not_mix_up_their_procedures :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, strings.concatenate({`
=== tools/a.odin
package a

import "../co"

helper :: proc() {
	co.wait(1)
}

main :: proc() {
	co.start(helper)
}
=== tools/b.odin
package b

import "../co"

helper :: proc() {}

run :: proc() {
	defer done()
	helper()
}

done :: proc() {}

main :: proc() {
	co.start(run)
}
=== tools/one.odin
package one
=== tools/two.odin
package two
`, testkit.COROUTINE_LIBRARY}, context.temp_allocator), {
		arguments = {"tools/b.odin"},
		output = "No problems in 1 file\n",
		messages = "note: The files in tools were checked one by one, because main is declared in a.odin and b.odin. If they belong together, keep only one main.\n",
	})
}

@(test)
procedures_that_call_each_other_hide_no_mistake_in_another_file :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, strings.concatenate({`
=== game/a.odin
package game

import "core:fmt"

first :: proc() {
	ping(fmt.tprintf("a"), 3)
}
=== game/b.odin
package game

import "core:fmt"

second :: proc() {
	pong(fmt.tprintf("b"), 3)
}
=== game/pair.odin
package game

import "../co"

ping :: proc(text: string, n: int) {
	pong(text, n)
	co.wait(1)
	use(text)
}

pong :: proc(text: string, n: int) {
	if n > 0 {
		ping(text, n - 1)
	}
}

use :: proc(text: string) {}
`, testkit.COROUTINE_LIBRARY}, context.temp_allocator))
	defer testkit.close_checked_project(project)
	FIRST :: `game/a.odin:6:7: warning: This temporary memory may be reused while 'ping' is paused
    game/pair.odin:8:6: 'ping' uses it here
`
	SECOND :: `game/b.odin:6:7: warning: This temporary memory may be reused while 'pong' is paused
    game/pair.odin:8:6: 'ping' uses it here
`
	IN_OTHER :: "note: 1 problem in other files is not shown.\n"
	testkit.expect_check(project, {arguments = {"game/a.odin"}, output = FIRST + "1 warning in 1 file\n", messages = IN_OTHER, exit_code = 1})
	testkit.expect_check(project, {arguments = {"game/b.odin"}, output = SECOND + "1 warning in 1 file\n", messages = IN_OTHER, exit_code = 1})
	testkit.expect_check(project, {output = FIRST + SECOND + "2 warnings in 5 files\n", exit_code = 1})
}
