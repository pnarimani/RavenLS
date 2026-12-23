package unit_tests

import "core:fmt"
import "core:testing"

@(test)
type_definition_sees_through_containers :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for type in ([]string{"Player", "^Player", "[^]Player", "[]Player", "[4]Player", "[dynamic]Player", "[dynamic; 8]Player", "#soa[]Player", "map[string]Player", "^[]^Player", "Maybe(Player)", "proc() -> Player", "proc() -> (Player, bool)"}) {
		expect_type_definition(t, fmt.tprintf(`
package game

<def|Player|> :: struct {{ health: int }}

main :: proc(value: %s) {{
	print(val<|>ue)
}}
`, type))
	}
}

@(test)
type_definition_of_a_map_offers_key_and_value :: proc(t: ^testing.T) {
	expect_type_definition(t, `
package game

<def|Id|> :: distinct int
<def|Player|> :: struct { health: int }

main :: proc(players: map[Id]Player) {
	print(play<|>ers)
}
`)
}

@(test)
type_definition_stops_at_distinct_types_and_follows_aliases :: proc(t: ^testing.T) {
	expect_type_definition(t, `
package game

Player :: struct {}
<def|Team|> :: distinct []Player

main :: proc(team: Team) { print(te<|>am) }
`)
	expect_type_definition(t, `
package game

<def|Player|> :: struct {}
Hero :: Player

hero: He<|>ro
`)
}

@(test)
type_definition_finds_the_types_of_members_and_values :: proc(t: ^testing.T) {
	expect_type_definition(t, `
package game

<def|Direction|> :: enum { North, South }

facing := Direction.Nor<|>th
`)
	expect_type_definition(t, `
package game

<def|Direction|> :: enum { North, South }
Player :: struct { facing: Direction }

main :: proc(player: ^Player) { player.fac<|>ing = .North }
`)
	expect_type_definition(t, `
package game

<def|Direction|> :: enum { North, South }
Player :: struct { facing: Direction }

main :: proc(player: ^Player) { player.facing = .No<|>rth }
`)
	expect_type_definition(t, `
package game

<def|Flags|> :: distinct bit_set[Flag]
Flag :: enum { A, B }

main :: proc(flags: Flags) { fl<|>ags += {.A} }
`)
}

@(test)
type_definition_of_a_generic_instance_is_the_generic_type :: proc(t: ^testing.T) {
	expect_type_definition(t, `
package game

<def|Table|> :: struct($Key, $Value: typeid) { keys: []Key }

main :: proc(scores: Table(string, int)) { print(sco<|>res) }
`)
	expect_type_definition(t, `
package game

<def|Player|> :: struct {}
Table :: struct($Key, $Value: typeid) { values: []Value }

main :: proc(scores: Table(string, Player)) { print(scores.val<|>ues) }
`)
}

@(test)
type_definition_of_a_call_is_the_type_of_its_results :: proc(t: ^testing.T) {
	expect_type_definition(t, `
package game

<def|Player|> :: struct {}
create :: proc(name: string) -> (player: ^Player, ok: bool) { return }

main :: proc() { player := cre<|>ate("a") }
`)
	expect_type_definition(t, `
package game

<def|Player|> :: struct {}
players: []Player

main :: proc() { print(players[0]<|>) }
`)
}

@(test)
type_definition_of_a_struct_without_name_is_the_struct :: proc(t: ^testing.T) {
	expect_type_definition(t, `
package game

settings: <def|struct|> { volume: f32 }

main :: proc() { print(set<|>tings) }
`)
}

@(test)
type_definition_needs_a_type_with_a_declaration :: proc(t: ^testing.T) {
	expect_no_type_definition(t, `
package game

main :: proc(count: int) { print(cou<|>nt) }
`)
	expect_no_type_definition(t, `
package game

main :: proc() { print(unkn<|>own) }
`)
}

@(test)
declaration_of_an_overload_is_the_group :: proc(t: ^testing.T) {
	expect_declaration(t, `
package game

area_circle :: proc(radius: f32) {}
area_rect :: proc(width, height: int) {}
<def|area|> :: proc{area_circle, area_rect}

main :: proc() { ar<|>ea(2, 3) }
`)
}

@(test)
declaration_of_a_name_from_using_is_the_using :: proc(t: ^testing.T) {
	expect_declaration(t, `
package game

Player :: struct { health: int }

heal :: proc(using <def|player|>: ^Player) { hea<|>lth += 1 }
`)
	expect_declaration(t, `
#+feature using-stmt
package game

Player :: struct { health: int }

heal :: proc(player: ^Player) {
	using <def|player|>
	hea<|>lth += 1
}
`)
}

@(test)
declaration_of_other_names_is_their_definition :: proc(t: ^testing.T) {
	expect_declaration(t, `
package game

foreign import libc "system:c"
foreign libc { <def|puts|> :: proc(text: cstring) --- }

main :: proc() { pu<|>ts("a") }
`)
}

@(test)
declaration_of_a_conversion_is_the_type :: proc(t: ^testing.T) {
	expect_declaration(t, `
package game

<def|Score|> :: distinct int

score := Sco<|>re(1)
`)
}
