package unit_tests

import "../testkit"
import "core:testing"

@(private = "file")
TALK :: `
=== talk/talk.odin
package talk

import "../co"

start :: proc() {
	further()
}

further :: proc() {
	last()
}

last :: proc() {}

show :: proc(name: string) {}
`

@(private = "file")
procedures_read :: proc(t: ^testing.T, main: string, loc := #caller_location) -> int {
	project := testkit.open_coroutine_project(t, main, loc)
	defer testkit.close_coroutine_project(project)
	return testkit.check_coroutine_file(project, "main.odin").procedures_read
}

@(test)
calls_are_not_followed_when_no_pause_could_matter :: proc(t: ^testing.T) {
	read := procedures_read(t, `
=== main.odin
package main

import "talk"

intro :: proc() {
	name := "guide"
	talk.start()
	talk.show(name)
	for i in 0 ..< 3 {
		talk.start()
	}
}
` + TALK)
	testing.expect_value(t, read, 1)
}

@(test)
a_parameter_used_after_a_call_is_not_followed_until_a_caller_needs_it :: proc(t: ^testing.T) {
	read := procedures_read(t, `
=== main.odin
package main

import "talk"

Game :: struct {
	turn: int,
}

intro :: proc(game: ^Game) {
	talk.start()
	game.turn = 1
}
` + TALK)
	testing.expect_value(t, read, 1)
}

@(test)
calls_are_followed_while_a_defer_is_pending :: proc(t: ^testing.T) {
	read := procedures_read(t, `
=== main.odin
package main

import "talk"

log :: proc() {}

intro :: proc() {
	defer log()
	talk.start()
}
` + TALK)
	testing.expect_value(t, read, 5)
}

@(test)
calls_are_followed_when_temporary_memory_is_used_after_them :: proc(t: ^testing.T) {
	read := procedures_read(t, `
=== main.odin
package main

import "talk"
import "core:fmt"

intro :: proc() {
	name := fmt.tprintf("guide %d", 1)
	talk.start()
	talk.show(name)
}
` + TALK)
	testing.expect(t, read > 1)
}

@(private = "file")
CHAIN :: `
=== main.odin
package main

import "talk"

log :: proc() {}

intro :: proc() {
	defer log()
	talk.start()
}
=== talk/talk.odin
package talk

import "../deep"

start :: proc() {
	further()
}

further :: proc() {
	deep.last()
}
`

@(private = "file")
QUIET_END :: `package deep

import "../co"

last :: proc() {}

other :: proc() {
	co.yield()
}
`

@(private = "file")
PAUSING_END :: `package deep

import "../co"

last :: proc() {
	co.yield()
}
`

@(test)
whether_a_procedure_can_pause_is_remembered :: proc(t: ^testing.T) {
	project := testkit.open_coroutine_project(t, CHAIN + "=== deep/deep.odin\n" + PAUSING_END)
	defer testkit.close_coroutine_project(project)
	first := testkit.check_coroutine_file(project, "main.odin")
	again := testkit.check_coroutine_file(project, "main.odin")
	testing.expect_value(t, first.warnings, 1)
	testing.expect_value(t, again.warnings, 1)
	testing.expect_value(t, again.procedures_read, 2)
}

@(test)
what_is_remembered_is_forgotten_when_a_procedure_far_below_changes :: proc(t: ^testing.T) {
	project := testkit.open_coroutine_project(t, CHAIN + "=== deep/deep.odin\n" + QUIET_END)
	defer testkit.close_coroutine_project(project)
	testing.expect_value(t, testkit.check_coroutine_file(project, "main.odin").warnings, 0)
	testing.expect_value(t, testkit.check_coroutine_file(project, "main.odin").warnings, 0)
	testkit.edit_coroutine_file(project, "deep/deep.odin", PAUSING_END)
	testing.expect_value(t, testkit.check_coroutine_file(project, "main.odin").warnings, 1)
	testkit.edit_coroutine_file(project, "deep/deep.odin", QUIET_END)
	testing.expect_value(t, testkit.check_coroutine_file(project, "main.odin").warnings, 0)
}

@(test)
procedures_that_call_each_other_are_remembered_rightly :: proc(t: ^testing.T) {
	project := testkit.open_coroutine_project(t, `
=== main.odin
package main

import "loop"

log :: proc() {}

first :: proc() {
	defer log()
	loop.outer(1)
}
=== second.odin
package main

import "loop"

second :: proc() {
	defer log()
	loop.inner(1)
}
=== third.odin
package main

import "loop"

third :: proc() {
	defer log()
	loop.quiet_a(1)
}
=== loop/loop.odin
package loop

import "../co"

outer :: proc(n: int) {
	inner(n)
	co.yield()
}

inner :: proc(n: int) {
	if n > 0 {
		outer(n - 1)
	}
}

quiet_a :: proc(n: int) {
	quiet_b(n)
}

quiet_b :: proc(n: int) {
	if n > 0 {
		quiet_a(n - 1)
	}
}
`)
	defer testkit.close_coroutine_project(project)
	testing.expect_value(t, testkit.check_coroutine_file(project, "main.odin").warnings, 1)
	testing.expect_value(t, testkit.check_coroutine_file(project, "second.odin").warnings, 1)
	testing.expect_value(t, testkit.check_coroutine_file(project, "third.odin").warnings, 0)
	third := testkit.check_coroutine_file(project, "third.odin")
	testing.expect_value(t, third.warnings, 0)
	testing.expect_value(t, third.procedures_read, 1)
}
