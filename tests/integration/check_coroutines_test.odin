package integration_tests

import "../testkit"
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
