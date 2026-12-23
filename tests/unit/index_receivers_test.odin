package unit_tests

import "../../src/index"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
expect_methods :: proc(t: ^testing.T, source: string, query: index.Receiver_Query, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, source, loc = loc)
	defer stop_index(indexed)
	lines := make([dynamic]string)
	for found in index.procedures_accepting(indexed.snapshot, query) {
		line := found.name
		if found.pkg.import_path != "" {
			line = fmt.tprintf("%s.%s", found.pkg.name, found.name)
		}
		if found.fit != .Exact {
			line = strings.concatenate({line, " ", strings.to_lower(fmt.tprint(found.fit))})
		}
		if found.adjustment != .None {
			line = strings.concatenate({line, " by ", strings.to_lower(fmt.tprint(found.adjustment))})
		}
		append(&lines, line)
	}
	expect_lines(t, lines[:], expected, loc)
}

@(private = "file")
SHAPES :: `
=== main.odin
package game

value :: proc(player: Player) {}
pointer :: proc(player: ^Player) {}
other :: proc(enemy: Enemy) {}
slice :: proc(items: []int) {}
array :: proc(items: [3]int) {}
long_array :: proc(items: [4]int) {}
growing :: proc(items: ^[dynamic]int) {}
table :: proc(items: map[string]int) {}
other_table :: proc(items: map[int]int) {}
word :: proc(text: string) {}
nothing :: proc() {}
Player :: struct {}
Enemy :: struct {}
`

@(test)
a_value_and_a_pointer_to_it_find_the_same_procedures :: proc(t: ^testing.T) {
	expect_methods(t, SHAPES, {type = `"/work".Player`}, {"value", "pointer by address"})
	expect_methods(t, SHAPES, {type = `^"/work".Player`}, {"pointer", "value by dereference"})
}

@(test)
arrays_and_maps_find_what_takes_them :: proc(t: ^testing.T) {
	expect_methods(t, SHAPES, {type = "[]int"}, {"slice"})
	expect_methods(t, SHAPES, {type = "[3]int"}, {"array", "slice by slice"})
	expect_methods(t, SHAPES, {type = "[dynamic]int"}, {"growing by address", "slice by slice"})
	expect_methods(t, SHAPES, {type = "map[string]int"}, {"table"})
}

@(test)
generic_procedures_accept_every_type_of_their_shape :: proc(t: ^testing.T) {
	source := `
package game

value :: proc(value: $T) {}
pointer :: proc(value: ^$T) {}
elements :: proc(values: $T/[]$E) {}
grown :: proc(values: ^$T/[dynamic]$E) {}
entries :: proc(values: $M/map[$K]$V) {}
to_int :: proc(values: map[$K]int) {}
sized :: proc(values: [$N]int) {}
known :: proc(values: [LENGTH]int) {}
pool :: proc(pool: ^Pool($T)) {}
whatever :: proc(value: any) {}
count :: proc(#any_int number: int) {}
Pool :: struct($T: typeid) {}
Path :: distinct [dynamic]int
`
	expect_methods(t, source, {type = "string"}, {"value generic", "pointer generic by address", "whatever anything"})
	expect_methods(t, source, {type = "u16"}, {"count", "value generic", "pointer generic by address", "whatever anything"})
	expect_methods(t, source, {type = "[]string"}, {"elements generic", "value generic", "pointer generic by address", "whatever anything"})
	expect_methods(t, source, {type = "map[string]int"}, {"entries generic", "to_int generic", "value generic", "pointer generic by address", "whatever anything"})
	expect_methods(t, source, {type = "map[string]bool"}, {"entries generic", "value generic", "pointer generic by address", "whatever anything"})
	expect_methods(t, source, {type = "[8]int"}, {"known generic", "sized generic", "value generic", "pointer generic by address", "elements generic by slice", "whatever anything"})
	expect_methods(t, source, {type = `"/work".Pool(int)`}, {"value generic", "pointer generic by address", "pool generic by address", "whatever anything"})
	expect_methods(t, source, {type = `"/work".Path`}, {"value generic", "grown generic by address", "pointer generic by address", "elements generic by slice", "whatever anything"})
}

@(test)
fields_with_using_lend_their_procedures :: proc(t: ^testing.T) {
	source := `
package game

heal :: proc(entity: ^Entity) {}
place :: proc(body: Body) {}
push :: proc(body: ^Body) {}
name :: proc(label: ^Label) {}
Body :: struct { x: int }
Label :: struct {}
Entity :: struct { using body: Body, other: Label }
Player :: struct { using entity: Entity, using label: ^Label }
Wall :: struct { body: Body }
`
	expect_methods(t, source, {type = `"/work".Player`}, {"name promoted", "place promoted", "heal promoted by address", "push promoted by address"})
	expect_methods(t, source, {type = `^"/work".Player`}, {"heal promoted", "name promoted", "push promoted", "place promoted by dereference"})
	expect_methods(t, source, {type = `"/work".Wall`}, {})
}

@(test)
other_names_of_a_type_find_the_same_procedures :: proc(t: ^testing.T) {
	source := `
=== main.odin
package game

import "vendor:raylib"

Point :: raylib.Vector2
Mine :: distinct [2]f32

move :: proc(point: Point) {}
plain :: proc(point: [2]f32) {}
apart :: proc(point: Mine) {}
=== vendor/raylib/raylib.odin
package raylib

Vector2 :: [2]f32

DrawPixel :: proc(position: Vector2) {}
`
	expect_methods(t, source, {type = "[2]f32"}, {"raylib.DrawPixel", "move", "plain"})
	expect_methods(t, source, {type = `"/odin/vendor/raylib".Vector2`}, {"raylib.DrawPixel", "move", "plain"})
	expect_methods(t, source, {type = `"/work".Mine`}, {"apart"})
}

@(test)
a_procedure_group_is_found_through_its_members :: proc(t: ^testing.T) {
	expect_methods(t, `
=== main.odin
package main
=== core/strings/strings.odin
package strings

split :: proc{split_text, split_letter, split_number}
@(private) split_text :: proc(text: string) {}
split_letter :: proc(text: string, letter: rune) {}
split_number :: proc(number: int) {}
`, {type = "string", name_prefix = "Spl"}, {"strings.split", "strings.split_letter"})
}

@(test)
private_procedures_are_only_offered_where_they_are_visible :: proc(t: ^testing.T) {
	source := `
=== game/player.odin
package game

open :: proc(value: int) {}
@(private) inside :: proc(value: int) {}
@(private = "file") here :: proc(value: int) {}
=== game/enemy.odin
package game
=== main.odin
package main
`
	expect_methods(t, source, {type = "int", from = "/work/main.odin"}, {"open"})
	expect_methods(t, source, {type = "int", from = "/work/game/enemy.odin"}, {"inside", "open"})
	expect_methods(t, source, {type = "int", from = "/work/game/player.odin"}, {"here", "inside", "open"})
	expect_methods(t, source, {type = "int", name_prefix = "in", from = "/work/game/player.odin"}, {"inside"})
	expect_methods(t, source, {type = "int", from = "/work/game/player.odin", limit = 2}, {"here", "inside"})
}

@(test)
a_group_without_a_name_lends_its_members_to_nobody :: proc(t: ^testing.T) {
	expect_methods(t, "package game\n\nheal :: proc(amount: int) {}\n_ :: proc{heal}\nafter :: proc(text: string) {}\n", {type = "int"}, {"heal"})
}

@(test)
other_names_of_a_procedure_are_offered_as_well :: proc(t: ^testing.T) {
	expect_methods(t, `
=== main.odin
package main

import "core:queue"

mine :: queue.enqueue
strange :: queue.number
=== core/queue/queue.odin
package queue

number :: proc(number: int) {}
push_back :: proc(text: string) {}
enqueue :: push_back
@(private) push_rune :: proc(text: ^string, letter: rune) {}
append_rune :: push_rune
push :: proc{append_rune, number}
add :: push
`, {type = "string"}, {"queue.enqueue", "mine", "queue.push_back", "queue.add by address", "queue.append_rune by address", "queue.push by address"})
}
