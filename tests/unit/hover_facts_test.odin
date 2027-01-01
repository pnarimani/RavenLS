package unit_tests

import "core:fmt"
import "core:strings"
import "core:testing"

@(test)
hover_tells_the_package_of_a_name_from_elsewhere :: proc(t: ^testing.T) {
	expect_hover(t, `
=== main.odin
package game

import "render"

main :: proc() { render.dr<|>aw() }
=== render/draw.odin
package render

draw :: proc() {}
`, "```odin\ndraw :: proc()\n```\n\nFrom package `render`")
	expect_no_hover_text(t, `
package game

draw :: proc() {}

main :: proc() { dr<|>aw() }
`, "From")
}

@(test)
hover_shows_constant_values_in_decimal_and_hexadecimal :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

FLAGS :: 1 << 8 | 3

main :: proc() { FLA<|>GS }
`, "Value: `259` = `0x103`")
	expect_hover(t, `
package game

MASK :: 0xff

main :: proc() { MA<|>SK }
`, "Value: `255`")
	expect_hover(t, `
package game

HALF :: 1.0 / 2

main :: proc() { HA<|>LF }
`, "Value: `0.5`")
	expect_hover(t, `
package game

NAME :: "Pong" + "!"

main :: proc() { NA<|>ME }
`, "Value: `\"Pong!\"`")
	expect_no_hover_text(t, `
package game

LIVES :: 3

main :: proc() { LI<|>VES }
`, "Value")
}

@(test)
hover_shows_enum_values_with_their_number :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

Direction :: enum { North = 4, South }

facing: Direction = .Sou<|>th
`, "```odin\nSouth\n```\n\nValue of `Direction`: `5`")
}

@(test)
hover_shows_size_alignment_and_offsets_of_a_struct :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

Player :: struct { alive: bool, name: string, health: i16 }

hero: Pla<|>yer
`, "Size 32 bytes, alignment 8\n\nOffsets: `alive` 0, `name` 8, `health` 24")
}

@(test)
hover_shows_the_size_of_unions_enums_and_other_types :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

Shape :: union { int, [4]f32 }

shape: Sha<|>pe
`, "Size 24 bytes, alignment 8")
	expect_hover(t, `
package game

Level :: enum u8 { Low }

level: Lev<|>el
`, "Size 1 byte, alignment 1")
}

@(test)
hover_shows_where_a_field_lies :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

Player :: struct { alive: bool, name: string }

main :: proc(player: ^Player) { player.na<|>me }
`, "Field of `Player` at offset 8, size 16 bytes, alignment 8")
	expect_hover(t, `
package game

Player :: struct { alive: bool, he<|>alth: int }
`, "Field of `Player` at offset 8, size 8 bytes, alignment 8")
	expect_hover(t, `
package game

Player :: struct { alive: bool, health: int }

hero := Player{hea<|>lth = 3}
`, "Field of `Player` at offset 8")
}

@(test)
hover_shows_the_bits_of_a_bit_field :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

WIDTH :: 2
Color :: bit_field u16 { red: u8 | 6, green: u8 | WIDTH, blue: u8 | 8 }

main :: proc(color: Color) { color.gre<|>en }
`, "Field of `Color`: 2 bits, starting at bit 6")
	expect_hover(t, `
package game

Color :: bit_field u16 { red: u8 | 6, green: u8 | 2 }

color: Col<|>or
`, "Size 2 bytes, alignment 2\n\nBits: `red` 0 to 5, `green` 6 to 7")
}

@(test)
hover_tells_through_which_using_a_field_is_reached :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

Vector :: struct { x, y: f32 }
Entity :: struct { id: int, using position: Vector }
Player :: struct { name: string, using entity: ^Entity }

main :: proc(player: Player) { player.<|>y }
`, "```odin\ny: f32\n```\n\nField of `Vector` at offset 4, size 4 bytes, alignment 4\n\nThrough `using entity: ^Entity`, `using position: Vector`")
}

@(test)
hover_tells_through_which_using_a_name_is_visible :: proc(t: ^testing.T) {
	expect_hover(t, `
#+feature using-stmt
package game

Entity :: struct { id: int }
Player :: struct { using entity: Entity }

main :: proc(using player: Player) { i<|>d }
`, "Through `using player: Player`, `using entity: Entity`")
	expect_hover(t, `
#+feature using-stmt
package game

Direction :: enum { North }

main :: proc() {
	using Direction
	facing := Nor<|>th
}
`, "Through `using Direction`")
	expect_hover(t, `
=== main.odin
#+feature using-stmt
package game

import "render"

main :: proc() {
	using render
	dr<|>aw()
}
=== render/draw.odin
package render

draw :: proc() {}
`, "Through `using render`")
}

@(test)
hover_shows_the_chosen_overload :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

area_circle :: proc(radius: f32) -> f32 { return radius }
// width times height
area_rect :: proc(width, height: int) -> int { return width * height }
area :: proc{area_circle, area_rect}

size := ar<|>ea(2, 3)
`, "```odin\narea_rect :: proc(width, height: int) -> int\n```\n\nChosen from the 2 procedures of `area`\n\n---\n\nwidth times height")
}

@(test)
hover_shows_all_overloads_that_fit_equally_well :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

heal_health :: proc(amount: f32) {}
heal_mana :: proc(amount: f16) {}
heal_name :: proc(name: string) {}
heal :: proc{heal_health, heal_mana, heal_name}

main :: proc() { he<|>al(2.5) }
`, "```odin\nheal_health :: proc(amount: f32)\nheal_mana :: proc(amount: f16)\n```\n\nThese procedures of `heal` fit equally well")
}

@(test)
hover_shows_what_generics_stand_for_in_a_call :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

largest :: proc(a, b: $T) -> T { return a }

value := larg<|>est(i32(1), 2)
`, "```odin\nlargest :: proc(a, b: $T) -> T\n```\n\nHere: `proc(a: i32, b: i32) -> i32`")
}

@(test)
hover_shows_what_generics_stand_for_in_a_struct :: proc(t: ^testing.T) {
	source := `
package game

Pool :: struct($T: typeid, $N: int) { items: [N]T, count: u8 }

main :: proc() {
	pool: Pool(u16, 4)
	pool.ite<|>ms
}
`
	expect_hover(t, source, "```odin\nitems: [N]T\n```\n\nHere: `[4]u16`")
	expect_hover(t, source, "at offset 0, size 8 bytes, alignment 2")
}

@(test)
hover_shows_what_an_alias_stands_for :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

// has a name
Player :: struct { name: string }
Hero :: Player

hero: He<|>ro
`, "```odin\nHero :: Player\n\nPlayer :: struct { name: string }\n```\n\nSize 16 bytes, alignment 8\n\nOffsets: `name` 0\n\n---\n\nhas a name")
}

@(test)
hover_on_an_import_shows_the_documentation_of_the_package :: proc(t: ^testing.T) {
	source := `
=== main.odin
package game

import gfx "ren<|>der"
=== render/draw.odin
package render
=== render/window.odin
// Draws the world.
package render
`
	expect_hover(t, source, "```odin\nimport gfx \"render\"\n```\n\n---\n\nDraws the world.")
	expect_hover(t, `
=== main.odin
package game

import "render"

main :: proc() { ren<|>der.draw() }
=== render/draw.odin
/*
Draws the world.
*/
package renderer

draw :: proc() {}
`, "```odin\nimport \"render\"\n```\n\nThe folder declares `package renderer`\n\n---\n\nDraws the world.")
}

@(test)
hover_on_the_package_clause_shows_its_documentation :: proc(t: ^testing.T) {
	expect_hover(t, `
// Keeps the score.
package ga<|>me
`, "```odin\npackage game\n```\n\n---\n\nKeeps the score.")
}

@(test)
hover_on_a_missing_import_says_so :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

import "ren<|>der"
`, "There is no such package")
}

@(test)
hover_shows_the_configured_value_of_a_constant :: proc(t: ^testing.T) {
	expect_hover(t, `
=== ravenls.json5
{"defines": {"LIVES": 5}}
=== main.odin
package game

MAX :: #con<|>fig(LIVES, 3)
`, "```odin\n#config(LIVES, 3)\n```\n\nValue: `5`, set by the define `LIVES`")
	expect_hover(t, `
package game

DEBUG_DRAW :: #config(DEBUG_DRAW, false)

main :: proc() { if DEBUG_<|>DRAW {} }
`, "Value: `false`, unless `-define:DEBUG_DRAW=...` changes it")
}

@(test)
hover_shows_values_of_literals :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

mask := 0x<|>ff
`, "Untyped integer\n\nValue: `255`")
	expect_hover(t, `
package game

mask := 25<|>5
`, "Untyped integer\n\nValue: `255` = `0xff`")
	expect_hover(t, `
package game

letter := 'a<|>'
`, "Untyped rune\n\n`U+0061`, `97`")
	expect_hover(t, `
package game

name := "a\tä<|>"
`, "Untyped string, 4 bytes")
	expect_hover(t, `
package game

ratio: f32 = 1.5e<|>3
`, "Untyped float\n\nValue: `1500`")
}

@(test)
hover_shows_the_type_of_expressions :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

main :: proc(speed: f32) {
	distance := speed <|>* 2
}
`, "```odin\nspeed * 2: f32\n```")
	expect_hover(t, `
package game

WIDTH :: 4

main :: proc() {
	area := WIDTH <|>* 5
}
`, "Value: `20` = `0x14`")
	expect_hover(t, `
package game

Player :: struct { health: int }

main :: proc(players: []Player, i: int) {
	first := players[i + 1]<|>
}
`, "```odin\nplayers[i + 1]: Player\n```")
}

@(test)
hover_tells_where_foreign_names_come_from :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

foreign import physics "physics.a"

@(default_calling_convention="c")
foreign physics {
	step :: proc(seconds: f32) ---
}

main :: proc() { st<|>ep(1) }
`, "```odin\nstep :: proc(seconds: f32)\n```\n\nForeign, from the library `physics`, with the calling convention `c`")
	expect_hover(t, `
package game

foreign import phy<|>sics "physics.a"
`, "```odin\nforeign import physics \"physics.a\"\n```")
}

@(test)
hover_shows_the_types_of_inferred_parameters :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

heal :: proc(amount := 1.5) { print(am<|>ount) }
`, "```odin\namount := 1.5\n```\n\nType: `f64`")
	expect_hover(t, `
package game

heal :: proc(amounts: ..int) { print(am<|>ounts) }
`, "```odin\namounts: ..int\n```\n\nHere: `[]int`")
	expect_hover(t, `
package game

heal :: proc(amount: $T) { print(am<|>ount) }
`, "```odin\namount: $T\n```")
}

@(test)
hover_shows_the_types_of_loop_and_switch_variables :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

main :: proc(names: map[string]int) {
	for name, age in names { print(a<|>ge) }
}
`, "```odin\nage: int\n```")
	expect_hover(t, `
package game

Shape :: union { int, f32 }

main :: proc(shape: Shape) {
	switch value in shape {
	case f32: print(val<|>ue)
	}
}
`, "```odin\nvalue: f32\n```")
}

@(test)
hover_shows_what_a_label_marks :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

main :: proc() {
	search: for i in 0..<10 {
		break sea<|>rch
	}
}
`, "```odin\nsearch: for i in 0..<10\n```")
}

@(test)
hover_shortens_large_declarations :: proc(t: ^testing.T) {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "package game\n\nLar<|>ge :: struct {\n")
	for i in 0 ..< 500 {
		fmt.sbprintf(&b, "\tfield_%d: int,\n", i)
	}
	strings.write_string(&b, "}\n")
	source := strings.to_string(b)
	expect_hover(t, source, "\tfield_58: int,\n\t// 441 more lines\n}\n```")
	expect_hover(t, source, "Size 4000 bytes, alignment 8")
	expect_no_hover_text(t, source, "`field_40`")
}

@(test)
hover_names_the_innermost_collection :: proc(t: ^testing.T) {
	expect_hover(t, `
=== ravenls.json5
{"collections": {"deep": "engine/parts", "engine": "engine"}}
=== main.odin
package game

import "deep:wheel"

main :: proc() { wheel.tu<|>rn() }
=== engine/parts/wheel/wheel.odin
package wheel

turn :: proc() {}
`, "From package `deep:wheel`")
	expect_hover(t, `
=== ravenls.json5
{"collections": {"engine": "engine", "zinner": "engine/parts"}}
=== main.odin
package game

import "zinner:wheel"

main :: proc() { wheel.tu<|>rn() }
=== engine/parts/wheel/wheel.odin
package wheel

turn :: proc() {}
`, "From package `zinner:wheel`")
}

@(test)
hover_tells_only_what_the_code_does_not_say :: proc(t: ^testing.T) {
	expect_no_hover_text(t, `
=== main.odin
package game

import "compass"

facing := compass.Direction.Nor<|>th
=== compass/compass.odin
package compass

Direction :: enum { North, South }
`, "From package")
	expect_no_hover_text(t, `
package game

Pool :: struct($T: typeid) { items: []T, count: int }

main :: proc(pool: Pool(u8)) { print(pool.co<|>unt) }
`, "Here:")
}
