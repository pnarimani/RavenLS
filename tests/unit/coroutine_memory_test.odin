package unit_tests

import "core:testing"

@(test)
temporary_memory_used_after_a_pause_is_reported :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"
import "core:fmt"
import "core:strings"

show :: proc(text: string) {}

intro :: proc(name: string) {
	greeting := fmt.tprintf("Hello %s", name)
	show(greeting)
	<cause: can pause here|co.wait(1)|>
	show(<warning: 'greeting' is in temporary memory|greeting|>)
}

path :: proc() {
	points := make([]int, 10, context.temp_allocator)
	parts, error := strings.split("a,b", ",", context.temp_allocator)
	list: [dynamic]int
	list = make([dynamic]int, context.temp_allocator)
	count := len(points)
	<cause|co.yield()|>
	_ = count
	_ = error
	_ = len(points)
	<warning|points|>[0] = 1
	_ = <warning|parts|>[0]
	append(&<warning|list|>, 1)
}
`)
}

@(test)
temporary_memory_is_followed_through_control_flow :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"
import "core:fmt"

show :: proc(text: string) {}

early :: proc(is_early: bool) {
	text := fmt.tprint("a")
	if is_early {
		co.wait(1)
		return
	}
	show(text)
}

either :: proc(is_slow: bool) {
	text := fmt.tprint("a")
	if is_slow {
		co.wait(1)
	} else {
		show(text)
	}
}

again :: proc() {
	text := fmt.tprint("a")
	co.wait(1)
	text = fmt.tprint("b")
	show(text)
	text = "c"
	co.wait(1)
	show(text)
}

loop :: proc() {
	text := fmt.tprint("a")
	for _ in 0 ..< 3 {
		show(<warning|text|>)
		co.wait(1)
	}
}

fresh :: proc() {
	for i in 0 ..< 3 {
		text := fmt.tprint(i)
		show(text)
		co.wait(1)
	}
}

letters :: proc() {
	text := fmt.tprint("a")
	for letter in <warning|text|> {
		co.wait(0.1)
	}
}

copied :: proc() {
	text := fmt.tprint("a")
	part := text[1:]
	co.wait(0.1)
	show(<warning|part|>)
}
`)
}

@(test)
temporary_memory_given_to_a_procedure_that_pauses_is_reported :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"
import "core:fmt"

print :: proc(letter: rune) {}
show :: proc(text: string) {}

say :: proc(seconds: f32, text: string) {
	for letter in <cause: 'say' uses it here|text|> {
		print(letter)
		co.wait(seconds)
	}
}

show_and_wait :: proc(text: string) {
	show(text)
	co.wait(1)
}

shout :: proc(text: string) {
	say(1, text)
}

intro :: proc(score: int) {
	say(0.1, <warning: may be reused while 'say' is paused|fmt.tprint(score)|>)
	show_and_wait(fmt.tprint(score))
	say(text = <warning|fmt.tprint(score)|>, seconds = 1)
	shout(<warning|fmt.tprint(score)|>)
	co.start(show_and_wait, fmt.tprint(score))
	co.start(shout, <warning|fmt.tprint(score)|>)
}
`)
}

@(test)
scratch_memory_and_plain_values_are_not_followed :: proc(t: ^testing.T) {
	expect_no_coroutine_problems(t, `
package main

import "base:runtime"
import "co"
import "core:strings"

Texture :: struct {
	id: u32,
}

load :: proc(path: cstring) -> Texture { return {} }
load_scene :: proc(temp_allocator: runtime.Allocator) -> ^Texture { return nil }
use :: proc(texture: Texture, scene: ^Texture) {}

intro :: proc(path: string) {
	texture := load(strings.clone_to_cstring(path, context.temp_allocator))
	scene := load_scene(context.temp_allocator)
	kept := strings.clone(path)
	co.wait(1)
	use(texture, scene)
	_ = kept[0]
}
`)
}

@(test)
deleting_memory_of_the_coroutine_is_reported :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"
import "core:strings"

Node :: struct {
	value: int,
}

work :: proc() {
	path := make([]int, 10, co.allocator())
	<warning: 'delete' uses another allocator|delete(path)|>
	node := new(Node, co.allocator())
	<warning: 'free' uses another allocator|free(node)|>
	name := strings.clone("a", allocator = co.allocator())
	defer <warning|delete(name)|>
	co.wait(1)
}

fine :: proc() {
	list := make([dynamic]int, co.allocator())
	delete(list)
	path := make([]int, 10, co.allocator())
	delete(path, co.allocator())
	own := make([]int, 10)
	delete(own)
}

changed :: proc() {
	context.allocator = co.allocator()
	path := make([]int, 10, co.allocator())
	delete(path)
}
`)
}

@(test)
memory_that_piles_up_in_an_endless_loop_is_reported :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"

patrol :: proc() {
	first := make([]int, 10, co.allocator())
	for {
		path := make([]int, 10, <warning: the loop never ends|co.allocator()|>)
		co.wait(1)
	}
}

aliased :: proc() {
	memory := co.allocator()
	for true {
		path := make([]int, 10, <warning|memory|>)
		co.wait(1)
	}
}

leaves :: proc() {
	for {
		path := make([]int, 10, co.allocator())
		co.wait(1)
		if path[0] > 0 {
			break
		}
	}
	outer: for {
		for {
			path := make([]int, 10, co.allocator())
			co.wait(1)
			if path[0] > 0 {
				break outer
			}
		}
	}
	for {
		path := make([]int, 10, co.allocator())
		co.wait(1)
		if path[0] > 0 {
			return
		}
	}
}

bounded :: proc(is_alive: ^bool) {
	for is_alive^ {
		path := make([]int, 10, co.allocator())
		co.wait(1)
	}
}

freed :: proc() {
	for {
		path := make([]int, 10, co.allocator())
		co.wait(1)
		free_all(co.allocator())
	}
}
`)
}

@(test)
memory_of_the_coroutine_that_gets_out_is_hinted :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"

Enemy :: struct {
	path: []int,
}

last_path: []int

find :: proc(enemy: ^Enemy) {
	enemy.path = <hint: 'enemy' may still hold it|make([]int, 10, co.allocator())|>
	found := make([]int, 10, co.allocator())
	last_path = <hint: 'last_path' may still hold it|found|>
	own: Enemy
	own.path = found
	other := new(Enemy, co.allocator())
	other.path = found
	co.wait(1)
}
`)
}

@(test)
a_local_variable_given_to_another_coroutine_is_hinted :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"

fade :: proc(amount: ^f32) {
	co.wait(1)
	amount^ = 1
}
set :: proc(amount: ^f32) { amount^ = 1 }
set_first :: proc(amount: ^f32) {
	amount^ = 1
	co.wait(1)
}
walk :: proc(path: []int) {
	for point in path {
		co.wait(f32(point))
	}
}

Game :: struct {
	amount: f32,
}

intro :: proc(game: ^Game) {
	amount: f32
	co.start(fade, <hint: may outlive this local variable|&amount|>)
	co.start(set, &amount)
	co.start(set_first, &amount)
	co.start(fade, &game.amount)
	co.wait_all(co.start(fade, &amount), co.start(fade, &amount))
	co.race(co.start(fade, &amount), co.timer(1))
	path := make([]int, 10, co.allocator())
	co.start(walk, <hint: may outlive this memory|path|>)
	waited := co.start(fade, &amount)
	co.wait(1)
	co.wait_for(waited)
	forgotten := co.start(fade, <hint|&amount|>)
	co.wait(1)
}

spawn :: proc() {
	amount: f32
	co.start(fade, <hint|&amount|>)
}

run :: proc() {
	amount: f32
	co.start(fade, &amount)
	co.update(1)
	co.destroy()
}

main :: proc() {
	amount: f32
	co.start(fade, &amount)
	run()
}
`)
}

@(test)
an_endless_loop_that_never_pauses_is_hinted :: proc(t: ^testing.T) {
	expect_coroutine_problems(t, `
package main

import "co"

think :: proc() {}

patrol :: proc() {
	co.wait(1)
	<hint: never pauses|for|> {
		think()
	}
}

spin :: proc() {
	<hint|for|> {
		think()
	}
}

not_started :: proc() {
	for {
		think()
	}
}

fine :: proc(callback: proc()) {
	for {
		co.yield()
	}
}

unknown :: proc(callback: proc()) {
	co.yield()
	for {
		callback()
	}
}

main :: proc() {
	co.start(spin)
	for {
		co.update(1)
	}
}
`)
}
