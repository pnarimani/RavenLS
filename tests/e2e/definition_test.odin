package e2e_tests

import "core:testing"

@(test)
definition_sees_through_a_using_field :: proc(t: ^testing.T) {
	source := `
package game

Entity :: struct { <def|health|>: int }
Player :: struct { using entity: Entity }

heal :: proc(player: ^Player) {
	player.hea<|>lth += 1
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_definition(client, source)
}

@(test)
definition_picks_the_overload_that_matches_the_arguments :: proc(t: ^testing.T) {
	source := `
package game

area_circle :: proc(radius: f32) -> f32 { return radius * radius * 3.14 }
<def|area_rect|> :: proc(width, height: int) -> int { return width * height }
area :: proc{area_circle, area_rect}

main :: proc() {
	size := ar<|>ea(2, 3)
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_definition(client, source)
}

@(test)
definition_reaches_the_libraries_of_the_compiler :: proc(t: ^testing.T) {
	source := `
package game

import "core:strings"

main :: proc() { strings.to_up<|>per("a") }
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_definition_in_library(client, source, "strings/conversion.odin", "to_upper")
}
