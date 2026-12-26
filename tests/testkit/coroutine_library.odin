package testkit

COROUTINE_LIBRARY :: `=== co/internal.odin
#+private
package co

import "base:runtime"

current: ^Coroutine

Coroutine :: struct {
	id:    u64,
	arena: runtime.Arena,
}

@(tag="pauses")
pause :: proc(loc: runtime.Source_Code_Location) {
	assert(current != nil, "not in a coroutine", loc)
}

launch :: proc(call: rawptr) -> Handle {
	return {current, 1}
}
=== co/co.odin
package co

import "base:runtime"

Handle :: struct {
	coroutine: ^Coroutine,
	id:        u64,
}

Signal :: struct {
	times_fired: u64,
}

start :: proc{start_0, start_1, start_2}

start_0 :: proc(p: proc(), owner: rawptr = nil, loc := #caller_location) -> Handle {
	return launch(rawptr(p))
}

start_1 :: proc(p: proc(a: $A), a: A, owner: rawptr = nil, loc := #caller_location) -> Handle {
	return launch(rawptr(p))
}

start_2 :: proc(p: proc(a: $A, b: $B), a: A, b: B, owner: rawptr = nil, loc := #caller_location) -> Handle {
	return launch(rawptr(p))
}

stop :: proc(handle: Handle) {}

is_running :: proc(handle: Handle) -> bool {
	return handle.id != 0
}

update :: proc(dt: f32) {}

destroy :: proc() {}

yield :: proc(loc := #caller_location) {
	pause(loc)
}

wait :: proc(seconds: f32, loc := #caller_location) {
	pause(loc)
}

wait_until :: proc(condition: proc(arg: $T) -> bool, arg: T, loc := #caller_location) {
	for !condition(arg) {
		pause(loc)
	}
}

wait_for :: proc{wait_for_signal, wait_for_handle}

wait_for_signal :: proc(signal: ^Signal, timeout: f32 = 0, loc := #caller_location) -> (fired: bool) {
	times_fired, before := &signal.times_fired, signal.times_fired
	pause(loc)
	return times_fired^ != before
}

wait_for_handle :: proc(handle: Handle, loc := #caller_location) {
	pause(loc)
}

wait_all :: proc(handles: ..Handle, loc := #caller_location) {
	pause(loc)
}

race :: proc(handles: ..Handle, loc := #caller_location) -> (winner: int) {
	pause(loc)
	return 0
}

timer :: proc(seconds: f32, loc := #caller_location) -> Handle {
	return start(proc(seconds: f32) { wait(seconds) }, seconds)
}

fire :: proc(signal: ^Signal) {
	signal.times_fired += 1
}

@(require_results)
allocator :: proc(loc := #caller_location) -> runtime.Allocator {
	return runtime.arena_allocator(&current.arena)
}

on_exit :: proc{on_exit_0, on_exit_1}

on_exit_0 :: proc(p: proc(), loc := #caller_location) {}

on_exit_1 :: proc(p: proc(arg: ^$T), arg: ^T, loc := #caller_location) {}
`
