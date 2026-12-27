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
