package e2e_tests

import "core:testing"

@(test)
inlay_hints_show_types_and_parameter_names :: proc(t: ^testing.T) {
	source := `
package main

import "core:strings"

repeat :: proc(text: string, count: int) -> string {
	return strings.repeat(text, count)
}

main :: proc() {
	line := repeat("-", 3)
	_ = line
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_hints(client, `
package main

import "core:strings"

repeat :: proc(text: string, count: int) -> string {
	return strings.repeat(text, count)
}

main :: proc() {
	line«: string» := repeat(«text:»"-", «count:»3)
	_ = line
}
`)
}

@(test)
inlay_hints_show_the_results_of_expansion_and_compression :: proc(t: ^testing.T) {
	source := `
package main

Position :: struct { x: int, y: f32 }

main :: proc(position: Position) {
	x, y := **position
	mixed := compress_values(1, "a")
	_, _, _ = x, y, mixed
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_hints(client, `
package main

Position :: struct { x: int, y: f32 }

main :: proc(position: Position) {
	x«: int», y«: f32» := **position
	mixed«: struct {v0: int, v1: string}» := compress_values(1, "a")
	_, _, _ = x, y, mixed
}
`)
}

@(test)
inlay_hints_show_every_value_that_compression_takes :: proc(t: ^testing.T) {
	source := `
package game

Position :: struct { x: int, y: f32 }

two :: proc() -> (int, string) { return 1, "a" }

main :: proc(position: Position) {
	a := compress_values(two())
	b := compress_values(**position)
	c := compress_values(missing(), 2)
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_hints(client, `
package game

Position :: struct { x: int, y: f32 }

two :: proc() -> (int, string) { return 1, "a" }

main :: proc(position: Position) {
	a«: struct {v0: int, v1: string}» := compress_values(two())
	b«: struct {v0: int, v1: f32}» := compress_values(**position)
	c := compress_values(missing(), 2)
}
`)
}
