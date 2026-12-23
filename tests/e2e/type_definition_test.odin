package e2e_tests

import "core:testing"

@(test)
type_definition_opens_the_struct_behind_a_slice_of_pointers :: proc(t: ^testing.T) {
	source := `
=== main.odin
package game

import "world"

main :: proc(enemies: []^world.Enemy) { print(ene<|>mies) }
=== world/enemy.odin
package world

<def|Enemy|> :: struct { health: int }
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_type_definition(client, source)
}

@(test)
declaration_opens_the_using_behind_a_name :: proc(t: ^testing.T) {
	source := `
package game

Player :: struct { health: int }

heal :: proc(using <def|player|>: ^Player) { hea<|>lth += 1 }
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_declaration(client, source)
}
