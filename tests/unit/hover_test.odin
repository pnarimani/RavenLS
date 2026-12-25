package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"

@(test)
hover_shows_the_procedure_as_its_author_wrote_it :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

Player :: struct { health: int }

heal :: proc(player: ^Player, amount := 5, times: int = 1) -> (health: int, ok: bool) #optional_ok {
	return player.health + amount * times, true
}

main :: proc() {
	player: Player
	he<|>al(&player)
}
`, "```odin\nheal :: proc(player: ^Player, amount := 5, times: int = 1) -> (health: int, ok: bool) #optional_ok\n```")
}

@(test)
hover_finds_nothing_between_declarations :: proc(t: ^testing.T) {
	expect_no_hover(t, `
package game

<|>

main :: proc() {}
`)
}

@(test)
hover_shows_constants_types_and_groups_as_written :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

MAX_HEA<|>LTH :: 4 * 25
`, "```odin\nMAX_HEALTH :: 4 * 25\n```")
	expect_hover(t, `
package game

LIM<|>IT : f32 : 4
`, "```odin\nLIMIT : f32 : 4\n```")
	expect_hover(t, `
package game

Player :: struct {
	name:   string, // shown above the head
	health: int,
}

hero: Pla<|>yer
`, "```odin\nPlayer :: struct {\n\tname:   string, // shown above the head\n\thealth: int,\n}\n```")
	expect_hover(t, `
package game

area_circle :: proc(radius: f32) -> f32 { return radius }
area_rect :: proc(width, height: int) -> int { return width * height }
ar<|>ea :: proc{area_circle, area_rect}
`, "```odin\narea :: proc{area_circle, area_rect}\n```")
}

@(test)
hover_shows_the_type_of_variables :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

speed, li<|>ves := 1.5, 3
`, "```odin\nlives: int = 3\n```")
	expect_hover(t, `
package game

wid<|>th, height: f32
`, "```odin\nwidth: f32\n```")
	expect_hover(t, `
package game

Player :: struct { health: int }

find :: proc() -> (player: ^Player, ok: bool) { return }

main :: proc() {
	player, ok := find()
	play<|>er.health = 1
}
`, "```odin\nplayer: ^Player\n```")
	expect_hover(t, `
package game

Player :: struct { health: int }

main :: proc() {
	players: map[string]Player
	for name, player in players {
		play<|>er
	}
}
`, "```odin\nplayer: Player\n```")
}

@(test)
hover_shows_parameters_and_fields_as_written :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

heal :: proc(amount, times: int = 5) { ti<|>mes }
`, "```odin\ntimes: int = 5\n```")
	expect_hover(t, `
package game

log :: proc(#any_int amo<|>unt: int, args: ..any, loc := #caller_location) {}
`, "```odin\n#any_int amount: int\n```")
	expect_hover(t, `
package game

log :: proc(loc := #caller_location) { l<|>oc }
`, "```odin\nloc := #caller_location\n```")
	expect_hover(t, `
package game

Vector :: struct { x, y: f32 }
Player :: struct { using position: Vector `+"`json:\"at\"`"+` }

main :: proc(player: Player) { player.posi<|>tion }
`, "```odin\nusing position: Vector `json:\"at\"`\n```")
	expect_hover(t, `
package game

Direction :: enum { North = 4, South }

main :: proc() { Direction.Nor<|>th }
`, "```odin\nNorth = 4\n```")
	expect_hover(t, `
package game

Color :: bit_field u32 { red: u8 | 6, green: u8 | 2 }

main :: proc(color: Color) { color.gre<|>en }
`, "```odin\ngreen: u8 | 2\n```")
}

@(test)
hover_removes_the_indentation_around_a_declaration :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

when true {
	Pla<|>yer :: struct {
		health: int,
	}
}
`, "```odin\nPlayer :: struct {\n\thealth: int,\n}\n```")
}

@(test)
hover_keeps_the_attributes_that_matter_to_a_caller :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

@(require_results, cold)
@(deprecated="use find_player")
@(private="file")
@(link_section="game")
fi<|>nd :: proc() -> int { return 1 }
`, "```odin\n@(require_results, deprecated=\"use find_player\", private=\"file\")\nfind :: proc() -> int\n```")
}

@(test)
hover_shows_the_comment_above_a_declaration :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

// not about heal

// Heals the player
// a little.
@(require_results)
heal :: proc() -> int { return 1 }

health := he<|>al()
`, "-> int\n```\n\n---\n\nHeals the player\na little.")
}

@(test)
hover_shows_the_comments_of_fields_and_enum_values :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

Player :: struct {
	name: string, // the name in the menu
	// how much is left
	health: int, // in percent
}

main :: proc(player: Player) { player.hea<|>lth }
`, "\n\n---\n\nhow much is left\n\nin percent")
	expect_hover(t, `
package game

Direction :: enum {
	North, // up
	South, // down
}

main :: proc() { Direction.Sou<|>th }
`, "\n\n---\n\ndown")
}

@(test)
hover_ignores_comments_that_belong_to_something_else :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

first := 1 // the first
second := 2

main :: proc() { sec<|>ond }
`, "```odin\nsecond: int = 2\n```")
	expect_no_hover_text(t, `
package game

first := 1 // the first
second := 2

main :: proc() { sec<|>ond }
`, "the first")
	expect_no_hover_text(t, `
package game

// adds two numbers
add :: proc(a: int, b: int) -> int { return a + <|>b }
`, "adds two")
}

@(test)
hover_answers_in_plain_text_when_the_editor_wants_that :: proc(t: ^testing.T) {
	source := `
package game

// Heals `+"`the player`"+`.
heal :: proc() {}

main :: proc() { he<|>al() }
`
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(source)
	options := testkit.default_options()
	options.markup = {lsp.PLAIN_TEXT}
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	expect_hover(client, source, "heal :: proc()\n\nHeals `the player`.")
	expect_no_hover_text(client, source, "```")
}

@(test)
hover_writes_facts_without_marks_in_plain_text :: proc(t: ^testing.T) {
	source := "package game\n\nCOUNT<|> :: 4 * 4\n"
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(source)
	options := testkit.default_options()
	options.markup = {lsp.PLAIN_TEXT}
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	expect_hover(client, source, "COUNT :: 4 * 4\n\nValue: 16 = 0x10")
}

@(test)
hover_keeps_the_tag_in_front_of_a_type :: proc(t: ^testing.T) {
	SOURCE :: `
package game

Vec :: struct { x, y: f32 }
Side :: enum { Left = 1, Right = 5 }

Lanes :: #simd[4]f32
Table :: #sparse[Side]int{.Left = 1, .Right = 2}
Some :: #partial [Side]int{.Left = 1}
Rows :: #row_major matrix[2, 2]f32
Holder :: struct { points: #soa[]Vec, near: #soa^#soa[]Vec, more: #soa[dynamic]Vec }

main :: proc(values: #soa[]Vec, holder: Holder) {
`
	for example in ([][2]string {
		{"Lan<|>es", "Lanes :: #simd[4]f32"},
		{"Tab<|>le", "Table :: #sparse[Side]int{.Left = 1, .Right = 2}"},
		{"So<|>me", "Some :: #partial [Side]int{.Left = 1}"},
		{"Ro<|>ws", "Rows :: #row_major matrix[2, 2]f32"},
		{"val<|>ues", "values: #soa[]Vec"},
		{"holder.poi<|>nts", "points: #soa[]Vec"},
		{"holder.ne<|>ar", "near: #soa^#soa[]Vec"},
		{"holder.mo<|>re", "more: #soa[dynamic]Vec"},
	}) {
		expect_hover(t, strings.concatenate({SOURCE, example[0], "\n}\n"}, context.temp_allocator), example[1])
	}
}

@(test)
hover_shows_the_value_of_texts :: proc(t: ^testing.T) {
	expect_hover(t, "\npackage game\n\n// raw\nRA<|>W :: `a\"b`\n", "```odin\nRAW :: `a\"b`\n```\n\n---\n\nraw")
	expect_hover(t, "\npackage game\n\nJOI<|>NED :: \"a`\" + \"b`\"\n", "Value: `` \"a`b`\" ``")
	expect_hover(t, strings.concatenate({"\npackage game\n\nLO<|>NG :: \"\" + \"", strings.repeat("a", 199, context.temp_allocator), "éaa\"\n"}, context.temp_allocator), "aaa\"` and 4 more bytes")
}

@(test)
hover_leaves_out_long_values_of_variables :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

na<|>me := "short"
`, "```odin\nname: string = \"short\"\n```")
	expect_hover(t, strings.concatenate({"\npackage game\n\nna<|>me := \"", strings.repeat("a", 90, context.temp_allocator), "\"\n"}, context.temp_allocator), "```odin\nname: string\n```")
}

@(test)
hover_shortens_long_declarations :: proc(t: ^testing.T) {
	fields :: proc(count: int) -> string {
		return strings.repeat("\tx: int,\n", count, context.temp_allocator)
	}
	expect_hover(t, strings.concatenate({"\npackage game\n\nLo<|>ng :: struct {\n", fields(60), "}\n"}, context.temp_allocator), "\tx: int,\n}\n```")
	expect_hover(t, strings.concatenate({"\npackage game\n\nLo<|>ng :: struct {\n", fields(61), "}\n"}, context.temp_allocator), "\t// 2 more lines\n}\n```")
}

@(test)
hover_shows_polymorphic_parameters_as_written :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

first :: proc($Ty<|>pe: typeid, values: []Type) -> Type { return values[0] }
`, "```odin\n$Type: typeid\n```")
}

@(test)
hover_shows_the_way_through_a_field_with_a_tag :: proc(t: ^testing.T) {
	source := "\npackage game\n\nBase :: struct { x: int }\nPoint :: struct { using base: Base `json:\"b\"` }\n\nmain :: proc(p: Point) { print(p.<|>x) }\n"
	expect_hover(t, source, "Through `` using base: Base `json:\"b\"` ``")
}

@(test)
a_type_is_shown_by_the_name_the_declaration_wrote :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

Vec :: [2]f32

position :: proc() -> Vec { return {} }

main :: proc() {
	a<|>t := position()
}
`, "```odin\nat: Vec = position()\n```")
}

@(test)
a_type_is_never_shown_as_a_built_in_type_that_it_is_not :: proc(t: ^testing.T) {
	expect_hover(t, `
=== main.odin
package main

import "c"

main :: proc() {
	wid<|>th := c.width()
}
=== c/c.odin
package c

int :: i32

width :: proc() -> int { return 1 }
`, "```odin\nwidth: i32 = c.width()\n```")
}

@(test)
hover_knows_the_names_declared_below_a_field_being_typed :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

main :: proc() {
	m: map[string]int
	x := m.
	data, ok := m["a"]
	_ = da<|>ta
}
`, "```odin\ndata: int\n```")
}

@(private = "file")
TWO_PROGRAM_FILES :: `
=== game/main.odin
package game

import "../lib"

main :: proc() {
	lib.chos<|>en()
}
=== lib/aaa.odin
#+build-project-name !game
package lib

chosen :: proc() -> string { return "" }
=== lib/mine.odin
#+build-project-name game
package lib

chosen :: proc() -> int { return 1 }
`

@(test)
hover_skips_library_files_the_program_is_not_built_with :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	sources := []string{TWO_PROGRAM_FILES, without_closing_brace(TWO_PROGRAM_FILES)}
	for source in sources {
		files, _ := testkit.parse_project(source)
		client := testkit.start_indexed_project(t, files)
		defer testkit.disconnect(client)
		expect_hover(client, source, "chosen :: proc() -> int")
	}
}

@(private = "file")
without_closing_brace :: proc(source: string) -> string {
	shortened, _ := strings.replace(source, "en()\n}", "en(\n", 1)
	return shortened
}

@(private = "file")
LIBRARY_OF_A_PROGRAM_AND_ITS_SPECS :: `
=== specs/specs.odin
package specs

import "../lib"

check :: proc() {
	_ = lib.wh<|>o
}
=== lib/a.odin
#+build-project-name specs
package lib

who :: 1
=== game/main.odin
package game

import "../lib"

main :: proc() {}
`

@(test)
a_package_without_main_that_nothing_imports_builds_the_library_too :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	half_typed, _ := strings.replace(LIBRARY_OF_A_PROGRAM_AND_ITS_SPECS, "o\n}", "o(\n", 1)
	for source in ([]string{LIBRARY_OF_A_PROGRAM_AND_ITS_SPECS, half_typed}) {
		files, _ := testkit.parse_project(source)
		client := testkit.start_indexed_project(t, files)
		defer testkit.disconnect(client)
		expect_hover(client, source, "who :: 1")
	}
}

@(test)
a_package_that_nothing_imports_is_compiled_under_its_own_name :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := `
=== specs/specs.odin
package specs

check :: proc() {
	_ = <|>hidden
}
=== specs/a.odin
#+build-project-name !specs
package specs

hidden :: 1
`
	files, _ := testkit.parse_project(source)
	client := testkit.start_indexed_project(t, files)
	defer testkit.disconnect(client)
	expect_no_hover(client, source)
}

@(private = "file")
ASKED_FROM_GAME :: `
=== game/main.odin
package game

import "../lib"

main :: proc() {
	_ = lib.chos<|>en()
}
=== tool/main.odin
package tool

import "../lib"

main :: proc() {
	_ = lib.chosen()
}
=== lib/aaa.odin
#+build-project-name tool
package lib

chosen :: proc() -> string { return "" }
=== lib/mine.odin
#+build-project-name game
package lib

chosen :: proc() -> int { return 1 }
`

@(private = "file")
ASKED_FROM_TOOL :: `
=== game/main.odin
package game

import "../lib"

main :: proc() {
	_ = lib.chosen()
}
=== tool/main.odin
package tool

import "../lib"

main :: proc() {
	_ = lib.chos<|>en()
}
=== lib/aaa.odin
#+build-project-name tool
package lib

chosen :: proc() -> string { return "" }
=== lib/mine.odin
#+build-project-name game
package lib

chosen :: proc() -> int { return 1 }
`

@(test)
hover_shows_the_variant_of_the_program_that_asks :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	sources := [2]string{ASKED_FROM_GAME, ASKED_FROM_TOOL}
	half_typed: [2]string
	for source, i in sources {
		half_typed[i], _ = strings.replace_all(source, "en()\n}", "en(\n")
	}
	for pair in ([][2]string{sources, half_typed}) {
		files, _ := testkit.parse_project(pair[0])
		client := testkit.start_indexed_project(t, files)
		defer testkit.disconnect(client)
		expect_hover(client, pair[0], "chosen :: proc() -> int")
		expect_hover(client, pair[1], "chosen :: proc() -> string")
		expect_hover(client, pair[0], "chosen :: proc() -> int")
	}
}

@(test)
hover_in_a_tagged_library_file_shows_the_variant_of_its_program :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := `
=== lib/mine.odin
#+build-project-name game
package lib

chosen :: proc() -> int { return 1 }

use :: proc() { _ = chos<|>en() }
=== lib/aaa.odin
#+build-project-name tool
package lib

chosen :: proc() -> string { return "" }
=== game/main.odin
package game

import "../lib"

main :: proc() {}
=== tool/main.odin
package tool

import "../lib"

main :: proc() {}
`
	files, _ := testkit.parse_project(source)
	client := testkit.start_indexed_project(t, files)
	defer testkit.disconnect(client)
	expect_hover(client, source, "chosen :: proc() -> int")
}
