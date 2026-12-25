package unit_tests

import "../testkit"
import "core:testing"

expect_coroutine_problems :: testkit.expect_coroutine_problems
expect_no_coroutine_problems :: testkit.expect_no_coroutine_problems

@(test)
a_defer_that_is_pending_during_a_pause_is_reported :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"

Game :: struct {
	is_locked: bool,
}

intro :: proc(game: ^Game) {
	game.is_locked = true
	<warning: skipped if the coroutine is stopped|defer game.is_locked = false|>
	<cause: can pause here|co.wait(1)|>
}
`)
}

@(test)
a_defer_that_ends_before_the_pause_is_fine :: proc(t: ^testing.T) {
	expect_no_coroutine_problems(t, `
package main

import "co"

log :: proc() {}

work :: proc() {
	{
		defer log()
		log()
	}
	if co.is_running({}) {
		defer log()
	}
	for i in 0 ..< 3 {
		co.yield()
		defer log()
		log()
	}
	defer log()
	log()
}
`)
}

@(test)
pauses_are_found_through_other_procedures_and_packages :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
=== main.odin
package main

import "talk"
import "co"

log :: proc() {}

intro :: proc() {
	<warning|defer log()|>
	<cause: can pause here|approach(3)|>
}

outro :: proc() {
	defer log()
	log()
}

approach :: proc(steps: int) {
	if steps > 0 {
		approach(steps - 1)
	}
	<cause: 'approach' can pause here|talk.say("hello")|>
}

spawn :: proc() {
	defer log()
	co.start(proc() { co.wait(1) })
}
=== talk/talk.odin
package talk

import "../co"

say :: proc(text: string) {
	for _ in text {
		<cause: 'say' can pause here|co.wait(0.1)|>
	}
}
`)
}

@(test)
procedure_groups_and_aliases_pause_like_their_members :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"

rest :: co.wait
hold :: proc{hold_short, hold_long}

hold_short :: proc() { co.yield() }
hold_long :: proc(seconds: f32) { rest(seconds) }

log :: proc() {}

a :: proc() {
	<warning|defer log()|>
	rest(1)
}

b :: proc() {
	<warning|defer log()|>
	hold(2)
}

c :: proc(signal: ^co.Signal) {
	<warning|defer log()|>
	co.wait_for(signal)
}

d :: proc() {
	<warning|defer log()|>
	co.wait_until(proc(n: int) -> bool { return n > 0 }, 3)
}
`)
}

@(test)
calls_that_cannot_be_followed_are_not_guessed :: proc(t: ^testing.T) {
	expect_no_coroutine_problems(t, `
package main

import "co"

Enemy :: struct {
	think: proc(),
}

log :: proc() {}

run :: proc(enemy: ^Enemy, callback: proc()) {
	defer log()
	enemy.think()
	callback()
	unknown()
	co.missing()
}
`)
}

@(test)
guards_that_hold_during_a_pause_are_reported :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"
import "core:sync"

work :: proc(mutex: ^sync.Mutex) {
	<warning: stays in effect while the coroutine is paused|sync.guard(mutex)|>
	co.wait(1)
}

short :: proc(mutex: ^sync.Mutex) {
	if sync.guard(mutex) {
		work_done()
	}
	co.wait(1)
	if <warning|sync.guard(mutex)|> {
		co.wait(1)
	}
}

work_done :: proc() {}
`)
}

@(test)
only_pauses_that_can_follow_a_defer_count :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"

log :: proc() {}

a :: proc(is_early: bool) {
	if is_early {
		co.wait(1)
		return
	}
	defer log()
	log()
}

b :: proc(is_early: bool) {
	<warning|defer log()|>
	if is_early {
		co.wait(1)
		return
	}
	log()
}

c :: proc() {
	defer log()
	return
	co.wait(1)
}

d :: proc() {
	<warning|defer log()|>
	defer co.wait(1)
	log()
}

e :: proc(kind: int) {
	switch kind {
	case 1:
		defer log()
		log()
		fallthrough
	case 2:
		co.wait(1)
	case:
		<warning|defer log()|>
		co.wait(1)
	}
}
`)
}

@(test)
main_and_cleanups_cannot_pause :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"

Game :: struct {
	score: int,
}

say_goodbye :: proc(game: ^Game) { co.wait(1) }
unlock :: proc(game: ^Game) { game.score = 0 }

intro :: proc(game: ^Game) {
	co.on_exit(unlock, game)
	co.on_exit(<warning: cleanup cannot pause|say_goodbye|>, game)
	co.on_exit(<warning: cleanup cannot pause|proc() { co.yield() }|>)
}

main :: proc() {
	game: Game
	co.start(intro, &game)
	co.start(proc() { co.wait(1) })
	<warning: 'main' is not a coroutine|say_goodbye(&game)|>
	<warning: 'main' is not a coroutine|co.wait(1)|>
}
`)
}

@(test)
a_cleanup_that_gets_a_local_variable_is_reported :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"

Game :: struct {
	score:   int,
	enemies: [4]int,
}

reset :: proc(score: ^int) { score^ = 0 }

global: int

intro :: proc(game: ^Game) {
	local: Game
	number := 1
	@(static) kept: int
	co.on_exit(reset, <warning: no longer exists|&number|>)
	co.on_exit(reset, <warning: no longer exists|&local.enemies[2]|>)
	co.on_exit(reset, &game.score)
	co.on_exit(reset, &global)
	co.on_exit(reset, &kept)
	for &enemy in game.enemies {
		co.on_exit(reset, &enemy)
	}
	for enemy in game.enemies {
		copied := enemy
		co.on_exit(reset, <warning: no longer exists|&copied|>)
	}
	pointer := &game.score
	co.on_exit(reset, pointer)
	co.on_exit(reset, &pointer^)
}
`)
}

@(test)
half_typed_code_gives_no_problems :: proc(t: ^testing.T) {
	expect_no_coroutine_problems(t, `
package main

import "co"

log :: proc() {}

a :: proc() {
	defer
	co.wait(
}

b :: proc() {
	defer log()
	co.
}

c :: proc() {
	for {
`)
	expect_no_coroutine_problems(t, `
package main

import "co"

a :: proc() {
	co.on_exit(, &)
	co.start()
	co.start(, &a)
	x := make([]int, , co.allocator()
	delete()
}
`)
}

@(test)
code_without_coroutines_has_no_problems :: proc(t: ^testing.T) {
	expect_no_coroutine_problems(t, `
package main

log :: proc() {}

wait :: proc() {}

main :: proc() {
	defer log()
	wait()
	for {}
}
`)
}
