package unit_tests

import "../../src/cancellation"
import "../../src/index"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
expect_methods :: proc(t: ^testing.T, source: string, query: index.Receiver_Query, expected: []string, loc := #caller_location) {
	query := query
	query.type = native_text(query.type)
	if query.from != "" {
		query.from = at(query.from)
	}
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
a_member_behind_a_condition_still_belongs_to_its_group :: proc(t: ^testing.T) {
	expect_methods(t, "package game\n\nclear_text :: proc(text: string) {}\nclear_number :: proc(number: int) {}\nclear :: proc{clear_text where ODIN_DEBUG, clear_number}\n", {type = "string"}, {"clear", "clear_text"})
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

@(test)
values_that_the_compiler_converts_come_late :: proc(t: ^testing.T) {
	source := `
package game

raw :: proc(data: rawptr) {}
many :: proc(players: [^]Player) {}
one :: proc(player: ^Player) {}
perhaps :: proc(player: Maybe(Player)) {}
perhaps_there :: proc(player: Maybe(^Player)) {}
either :: proc(target: Target) {}
any_target :: proc(target: Pointed) {}
other :: proc(other: Other) {}
Player :: struct {}
Hero :: Player
Target :: union { Hero, int }
Pointed :: union { ^Player }
Other :: union { string }
`
	expect_methods(t, source, {type = `"/work".Player`}, {"one by address", "either converted", "perhaps converted"})
	expect_methods(t, source, {type = `^"/work".Player`}, {"one", "any_target converted", "many converted", "perhaps_there converted", "raw converted"})
	expect_methods(t, source, {type = `[^]"/work".Player`}, {"many", "one converted", "raw converted"})
}

@(test)
other_names_are_followed_inside_a_type :: proc(t: ^testing.T) {
	source := `
=== main.odin
package game

import "core:c"

Row :: []c.int
Handle :: ^Player
Hero :: Player
Player :: struct {}

numbers :: proc(values: []i32) {}
c_numbers :: proc(values: []c.int) {}
row :: proc(values: Row) {}
rows :: proc(values: [2]Row) {}
table :: proc(values: map[string]c.int) {}
bytes :: proc(values: [0x1_0]byte) {}
handle :: proc(handle: Handle) {}
hero :: proc(hero: ^Hero) {}
heroes :: proc(heroes: map[int]^Hero) {}
=== core/c/c.odin
package c

import "base:builtin"

int :: builtin.i32
`
	for type in ([]string{"[]i32", `[]"/odin/core/c".int`, `"/work".Row`}) {
		expect_methods(t, source, {type = type}, {"c_numbers", "numbers", "row"})
	}
	expect_methods(t, source, {type = "[2][]i32"}, {"rows"})
	expect_methods(t, source, {type = "map[string]i32"}, {"table"})
	expect_methods(t, source, {type = "[16]u8"}, {"bytes"})
	expect_methods(t, source, {type = `^"/work".Player`}, {"handle", "hero"})
	expect_methods(t, source, {type = `"/work".Handle`}, {"handle", "hero"})
	expect_methods(t, source, {type = `map[int]^"/work".Player`}, {"heroes"})
}

@(test)
a_package_with_its_own_int_takes_no_other_int :: proc(t: ^testing.T) {
	source := `
=== main.odin
package main

own :: proc(value: int) {}
=== core/c/c.odin
package c

import "base:builtin"

int :: builtin.i32
size :: builtin.int

absolute :: proc(value: int) {}
measure :: proc(value: builtin.int) {}
sized :: proc(value: size) {}
initial :: proc(value := 5) {}
=== core/c/more.odin
package c

negate :: proc(value: int) {}
list :: proc(values: []int) {}
`
	expect_methods(t, source, {type = "int"}, {"c.initial", "c.measure", "own", "c.sized"})
	expect_methods(t, source, {type = "i32"}, {"c.absolute", "c.negate"})
	expect_methods(t, source, {type = "[]i32"}, {"c.list"})
	expect_methods(t, source, {type = `"/odin/core/c".int`}, {"c.absolute", "c.negate"})
}

@(test)
an_edited_file_knows_the_types_of_its_package :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "\n=== game/types.odin\npackage game\n\nint :: i32\n=== game/player.odin\npackage game\n=== game/other.odin\npackage game\n")
	defer stop_index(indexed)
	change_in_index(indexed, "game/player.odin", "package game\n\nheal :: proc(amount: int) {}\n")
	testing.expect_value(t, len(index.procedures_accepting(indexed.snapshot, {type = "int"})), 0)
	testing.expect_value(t, len(index.procedures_accepting(indexed.snapshot, {type = "i32"})), 1)
	change_in_index(indexed, "game/types.odin", nil)
	change_in_index(indexed, "game/player.odin", "package game\n\nheal :: proc(amount: int) {}\n")
	testing.expect_value(t, len(index.procedures_accepting(indexed.snapshot, {type = "int"})), 1)
}

@(test)
a_generic_struct_lends_the_procedures_of_its_instance :: proc(t: ^testing.T) {
	source := `
package game

whole :: proc(base: Base(int, 4)) {}
other :: proc(base: Base(string, 4)) {}
every :: proc(base: ^Base($T, $N)) {}
nested :: proc(items: []f32) {}
Base :: struct($T: typeid, $N: int) {}
Derived :: struct($N: int, $E: typeid) { using base: Base(E, N), using items: []E }
`
	expect_methods(t, source, {type = `"/work".Derived(4,int)`}, {"whole promoted", "every generic by address"})
	expect_methods(t, source, {type = `"/work".Derived(8,f32)`}, {"nested promoted", "every generic by address"})
}

@(test)
types_without_a_name_are_only_candidates :: proc(t: ^testing.T) {
	expect_methods(t, `
package game

call :: proc(run: proc(value: int)) {}
call_all :: proc(runs: []proc()) {}
named :: proc(value: int) {}
`, {type = "proc"}, {"call generic"})
}

@(test)
a_type_chosen_by_a_condition_is_followed :: proc(t: ^testing.T) {
	source := `
=== main.odin
package main
=== core/c/c.odin
package c

import "base:builtin"

long :: builtin.i32 when ODIN_OS == .Windows || size_of(builtin.rawptr) == 4 else builtin.i64
add :: proc(value: long) {}
`
	expect_methods(t, source, {type = "i64"}, {"c.add"})
	expect_methods(t, source, {type = "i32"}, {})
}

@(test)
a_cancelled_question_finds_no_procedure :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "package game\n\nheal :: proc(amount: int) {}\n")
	defer stop_index(indexed)
	token: cancellation.Token
	testing.expect_value(t, len(index.procedures_accepting(indexed.snapshot, {type = "int"}, &token)), 1)
	cancellation.cancel(&token)
	testing.expect_value(t, len(index.procedures_accepting(indexed.snapshot, {type = "int"}, &token)), 0)
}

@(test)
every_instance_of_a_generic_type_is_accepted_by_its_bare_name :: proc(t: ^testing.T) {
	expect_methods(t, `
package game

drain :: proc(pool: ^$T/Pool) {}
Pool :: struct($E: typeid, $N: int) {}
`, {type = `^"/work".Pool([]int,4)`}, {"drain"})
}

@(test)
types_that_borrow_from_each_other_end :: proc(t: ^testing.T) {
	expect_methods(t, `
package game

heal :: proc(a: ^A) {}
A :: struct { using b: ^B }
B :: struct { using a: ^A }
C :: D
D :: C
`, {type = `^"/work".B`}, {"heal promoted"})
	expect_methods(t, "package game\n\nopen :: proc(c: C) {}\nC :: D\nD :: C\n", {type = `"/work".C`}, {"open"})
}

@(test)
merged_edits_keep_what_is_known_about_types :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "package main\n")
	defer stop_index(indexed)
	change_in_index(indexed, "game/types.odin", "package game\n\nint :: i32\nPlayer :: struct {}\nTarget :: union { Player }\n")
	change_in_index(indexed, "game/open.odin", "package game\n\nopen :: proc(target: Target) {}\n")
	for i in 0 ..< 4 {
		change_in_index(indexed, "game/player.odin", fmt.tprintf("package game\n\nheal :: proc(amount: int) {{}}\nedit :: %d\n", i))
	}
	testing.expect_value(t, len(index.procedures_accepting(indexed.snapshot, {type = native_text(`"/work/game".Player`)})), 1)
	testing.expect_value(t, len(index.procedures_accepting(indexed.snapshot, {type = "i32"})), 1)
	testing.expect_value(t, len(index.procedures_accepting(indexed.snapshot, {type = "int"})), 0)
}

@(test)
another_name_leads_to_its_latest_type :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "\n=== main.odin\npackage main\n\nA :: struct {}\nB :: struct {}\ntake_a :: proc(a: A) {}\ntake_b :: proc(b: B) {}\n=== name.odin\npackage main\n\nName :: A\n")
	defer stop_index(indexed)
	change_in_index(indexed, "name.odin", "package main\n\nName :: B\n")
	found := index.procedures_accepting(indexed.snapshot, {type = native_text(`"/work".Name`)})
	testing.expect_value(t, len(found), 1)
	testing.expect_value(t, found[0].name, "take_b")
}

@(test)
a_type_that_borrows_from_a_larger_one_ends :: proc(t: ^testing.T) {
	expect_methods(t, `
package game

heal :: proc(node: Node(int)) {}
Node :: struct($T: typeid) { using next: ^Node([]T) }
`, {type = `"/work".Node(int)`}, {"heal"})
}

@(test)
a_name_for_two_of_itself_ends :: proc(t: ^testing.T) {
	expect_methods(t, `
package game

open :: proc(pair: Pair) {}
Pair :: map[Pair]Pair
`, {type = `"/work".Pair`}, {"open"})
}

@(test)
a_type_that_borrows_from_twice_itself_ends :: proc(t: ^testing.T) {
	expect_methods(t, `
package game

heal :: proc(node: Node(int)) {}
Node :: struct($T: typeid) { using next: ^Node(map[T]T), using last: ^Node([]T) }
`, {type = `"/work".Node(int)`}, {"heal"})
}

@(test)
names_that_double_at_every_step_end :: proc(t: ^testing.T) {
	source := strings.builder_make(context.temp_allocator)
	strings.write_string(&source, "package game\n\nopen :: proc(value: Name_0) {}\n")
	for i in 0 ..< 60 {
		fmt.sbprintf(&source, "Name_%d :: map[Name_%d]Name_%d\n", i, i + 1, i + 1)
	}
	expect_methods(t, strings.to_string(source), {type = `"/work".Name_0`}, {"open"})
}
