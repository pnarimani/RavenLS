package e2e_tests

import "core:strings"
import "core:testing"

@(private = "file")
TYPES_ON :: `=== ravenls.json
{"inlay_hints": {"declaration_types": true, "multiple_result_types": true}}
`

@(private = "file")
SOURCE :: `
package main

import "core:strings"

Side :: enum {
	Left,
}

WIDTH :: 4

SIZE :: WIDTH * 2

repeat :: proc(text: string, count: int) -> (line: string, fits: bool) {
	return strings.repeat(text, count), true
}

main :: proc() {
	line, fits := repeat("-", SIZE)
	all := []string{line}
	for part in all {
		_, _ = part, fits
	}
	side := Side.Left
	_ = strings.repeat(line, 2)
}
`

@(test)
inlay_hints_only_name_parameters_until_asked_for_more :: proc(t: ^testing.T) {
	client := start_server(t, SOURCE)
	defer stop_server(client)
	expect_hints(client, `
package main

import "core:strings"

Side :: enum {
	Left,
}

WIDTH :: 4

SIZE :: WIDTH * 2

repeat :: proc(text: string, count: int) -> (line: string, fits: bool) {
	return strings.repeat(text, count), true
}

main :: proc() {
	line, fits := repeat(«text:»"-", «count:»SIZE)
	all := []string{line}
	for part in all {
		_, _ = part, fits
	}
	side := Side.Left
	_ = strings.repeat(line, «count:»2)
}
`)
}

@(test)
inlay_hints_show_in_every_place_that_is_switched_on :: proc(t: ^testing.T) {
	config :: `=== ravenls.json
{"inlay_hints": {
	"declaration_types": true, "multiple_result_types": true, "loop_types": true,
	"return_names": true, "enum_values": true, "constant_values": true,
}}
`
	client := start_server(t, strings.concatenate({SOURCE, config}, context.temp_allocator))
	defer stop_server(client)
	expect_hints(client, `
package main

import "core:strings"

Side :: enum {
	Left«= 0»,
}

WIDTH :: 4

SIZE :: WIDTH * 2«= 8»

repeat :: proc(text: string, count: int) -> (line: string, fits: bool) {
	return «line =»strings.repeat(text, count), «fits =»true
}

main :: proc() {
	line«: string», fits«: bool» := repeat(«text:»"-", «count:»SIZE)
	all := []string{line}
	for part«: string» in all {
		_, _ = part, fits
	}
	side := Side.Left
	_ = strings.repeat(line, «count:»2)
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
	client := start_server(t, strings.concatenate({source, TYPES_ON}, context.temp_allocator))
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
	client := start_server(t, strings.concatenate({source, TYPES_ON}, context.temp_allocator))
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
