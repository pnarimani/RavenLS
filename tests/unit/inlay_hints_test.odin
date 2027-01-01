package unit_tests

import "core:testing"

@(private = "file")
TYPES_ON :: `
=== ravenls.json5
{"inlay_hints": {"declaration_types": true, "multiple_result_types": true, "loop_types": true}}
`

@(private = "file")
TYPES_ON_IN_A_DIFF :: `=== ravenls.json5
 {"inlay_hints": {"declaration_types": true, "multiple_result_types": true, "loop_types": true}}
`

@(test)
variables_without_a_written_type_show_it :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

Player :: struct {
	name: string,
}

find :: proc() -> (Player, bool) {
	return {}, true
}

step :: proc(table: map[string]int) {
	player«: Player», found«: bool» := find()
	score«: int» := table["x"] or_else 0
	name«: string» := player.name
	for item«: rune», index in name {
		_, _ = item, index
	}
	for key«: string», value«: int» in table {
		_, _ = key, value
	}
	for i in 0 ..< 3 {
		_ = i
	}
	count«: int», ok := table["y"]
	_, _, _ = count, ok, score
}
` + TYPES_ON)
}

@(test)
obvious_values_have_no_type_hint :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

Player :: struct {}

Side :: enum {
	Left,
}

step :: proc(data: []u8, any_value: any) {
	a := 1
	b := "text"
	c := -2.5
	d := true
	e := Player{}
	f := &Player{}
	g := int(5)
	h := new(Player)
	i := make([]int, 5)
	j := cast(f32)a
	k := Side.Left
	l := []u8(b)
	m := any_value.(int)
	n := 1 << 4
	_ := data
	x: int = 3
	CONSTANT :: 4
}
` + TYPES_ON)
}

@(test)
parameter_names_show_where_they_help :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

Player :: struct {
	position: [2]f32,
}

move :: proc(player: ^Player, distance: int, instantly := false) {}

set_name :: proc(name: string) {}

set_visible :: proc(visible: bool) {}

sum :: proc(start: int, numbers: ..int) {}

step :: proc(player: ^Player, the_distance: int, instantly: bool) {
	move(player, «distance:»10, «instantly:»true)
	move(player, the_distance, instantly)
	move(distance = 1, player = player)
	move(player, «distance:»the_distance + 1)
	set_name("x")
	set_visible(«visible:»true)
	sum(«start:»1, «numbers:»2, 3, 4)
}
`)
}

@(test)
a_group_shows_the_names_of_the_chosen_member :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

area_of_square :: proc(side: int, scale: int) -> int {
	return side * side * scale
}

area_of_box :: proc(width: f32, height: f32) -> f32 {
	return width * height
}

area :: proc{area_of_square, area_of_box}

step :: proc() {
	a«: int» := area(«side:»2, «scale:»3)
	b«: f32» := area(«width:»2.5, «height:»3.5)
}
` + TYPES_ON)
}

@(test)
methods_called_with_an_arrow_skip_the_receiver :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

Counter :: struct {
	add: proc(counter: ^Counter, amount: int, times: int),
}

step :: proc(counter: ^Counter) {
	counter->add(«amount:»1, «times:»2)
}
`)
}

@(test)
builtin_procedures_and_format_strings_have_no_parameter_hints :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

import "core:fmt"

step :: proc(list: ^[dynamic]int) {
	append(list, 1)
	inject_at(list, 0, 2)
	fmt.printf("%v %v", 1, 2)
	fmt.println("a", "b")
}
`)
}

@(test)
accepting_a_type_hint_writes_the_type :: proc(t: ^testing.T) {
	expect_accepted_hints(t, ` package main
 
 import "core:strings"
 
 Player :: struct {
 	name: string,
 }
 
 find :: proc() -> (Player, bool) {
 	return {}, true
 }
 
 twice :: proc() -> (int, int) {
 	return 1, 2
 }
 
 step :: proc() {
-	player := find_player()
+	player: Player = find_player()
 	other, found := find()
-	a, b := twice()
+	a, b: int = twice()
-	builder := strings.builder_make()
+	builder: strings.Builder = strings.builder_make()
-	list:=make_list()
+	list: [dynamic]^Player =make_list()
-	for i := find_count(); i < 3; i += 1 {
+	for i: int = find_count(); i < 3; i += 1 {
 	}
 }
 
 find_player :: proc() -> Player {
 	return {}
 }
 
 make_list :: proc() -> [dynamic]^Player {
 	return nil
 }
 
 find_count :: proc() -> int {
 	return 0
 }
` + TYPES_ON_IN_A_DIFF)
}

@(test)
types_that_cannot_be_written_are_shown_but_not_inserted :: proc(t: ^testing.T) {
	expect_accepted_hints(t, ` package main
 
 anonymous :: proc() -> struct{x: int} {
 	return {}
 }
 
 step :: proc() {
 	value := anonymous()
 	handler := step
 	location := here()
 }
 
 here :: proc(location := #caller_location) -> type_of(location) {
 	return location
 }
` + TYPES_ON_IN_A_DIFF)
}

@(test)
long_types_are_cut_and_kept_in_the_tooltip :: proc(t: ^testing.T) {
	expect_hint_detail(t, `
package main

Very_Long_Name_Of_A_Component :: struct {}

make_table :: proc() -> map[string][dynamic]Very_Long_Name_Of_A_Component {
	return nil
}

step :: proc() {
	table := make_table()
}
` + TYPES_ON, ": map[string][dynamic]Very_Long_N…", "map[string][dynamic]Very_Long_Name_Of_A_Component")
}

@(test)
a_hinted_type_leads_to_its_declaration :: proc(t: ^testing.T) {
	expect_hint_target(t, `
package main

<def|Player|> :: struct {}

find :: proc() -> ^Player {
	return nil
}

step :: proc() {
	player := find()
}
` + TYPES_ON, "Player")
}

@(test)
a_hinted_parameter_leads_to_its_declaration :: proc(t: ^testing.T) {
	expect_hint_target(t, `
package main

move :: proc(<def|distance|>: int, other: int) {}

step :: proc() {
	move(1, 2)
}
`, "distance")
}

@(test)
hints_count_utf16_columns_with_crlf_lines :: proc(t: ^testing.T) {
	expect_hints(t, "\ufeffpackage main\r\n\r\nget :: proc(amount: int, other: int) -> int {\r\n\treturn 0\r\n}\r\n\r\nstep :: proc() {\r\n\t/* 😀 häh */ wert«: int» := get(«amount:»1, «other:»2)\r\n}\r\n" + TYPES_ON)
}

@(test)
one_letter_parameters_only_name_numbers_and_constants :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

place :: proc(s: string, x: int, b: bool) {}

step :: proc(name: string, count: int, flag: bool) {
	place(name, count, flag)
	place("a", «x:»-2, «b:»true)
}
`)
}

@(test)
type_hints_keep_the_name_the_declaration_wrote :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

Vec :: [2]f32
Long :: int
Callback :: proc()
Shape :: struct {
	corners: [3]Vec,
	count:   Long,
}

position :: proc() -> Vec { return {} }
ticks :: proc() -> Long { return 0 }
handler :: proc() -> Callback { return nil }
first :: proc(values: []$T) -> T { return values[0] }

step :: proc(shape: Shape, longs: []Long, ints: []int) {
	at«: Vec» := position()
	corner«: Vec» := shape.corners[0]
	x«: f32» := corner.x
	count«: Long» := shape.count
	twice«: Long» := 2 * ticks()
	more«: Long» := ticks() + 1
	on«: Callback» := handler()
	long«: Long» := first(longs)
	plain«: int» := first(ints)
	again«: Long» := first(longs)
	corners«: [3]Vec» := shape.corners
	pointer«: ^Vec» := &at
}
` + TYPES_ON)
}

@(test)
types_of_packages_that_are_not_imported_say_their_package :: proc(t: ^testing.T) {
	expect_hints(t, `=== main.odin
package main

import "middle"

letters :: proc() -> bit_set['a'..='z'] { return {} }

step :: proc() {
	file«: ^syntax.File» := middle.open()
	used«: bit_set['a'..='z']» := letters()
}
=== middle/middle.odin
package middle

import "../syntax"

open :: proc() -> ^syntax.File { return nil }
=== syntax/syntax.odin
package syntax

File :: struct {}
` + TYPES_ON)
}

@(test)
second_answers_and_indexes_have_no_type_hint :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

step :: proc(table: map[string]int, list: []string, value: any, letters: string, sizes: map[int]int) {
	count«: int», seen := table["x"]
	number, fits := value.(int)
	for item«: string», index in list {
		_, _ = item, index
	}
	for letter«: rune», at in letters {
		_, _ = letter, at
	}
	for key«: int», amount«: int» in sizes {
		_, _ = key, amount
	}
	_, _, _, _ = count, seen, number, fits
}
` + TYPES_ON)
}

@(test)
parameter_names_that_add_nothing_are_left_out :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

Color :: distinct [4]u8

RED :: Color{255, 0, 0, 255}

Player :: struct {}

draw :: proc(color: Color, size: int) {}

send :: proc(buf: []u8, player: ^Player) {}

lerp :: proc(a: f32, b: f32, p0: int) {}

step :: proc(hero: ^Player, buf: [8]u8, from: f32, count: int) {
	draw(RED, «size:»4)
	draw(Color{1, 2, 3, 4}, «size:»4)
	send(buf[:], hero)
	send(buf[1:], hero)
	lerp(from, from, count)
	lerp(«a:»1, «b:»2, «p0:»3)
}
`)
}

@(test)
loops_over_a_type_have_no_type_hint :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

Side :: enum {
	Left,
	Right,
}

step :: proc() {
	for side in Side {
		_ = side
	}
}
` + TYPES_ON)
}

@(test)
several_results_count_as_several_arguments :: proc(t: ^testing.T) {
	expect_hints(t, `
package main

pair :: proc() -> (int, int) { return 1, 2 }

move :: proc(first, second, distance: int) {}

step :: proc() {
	move(pair(), «distance:»10)
}
`)
}

@(test)
a_setting_that_nobody_knows_leaves_hints_on :: proc(t: ^testing.T) {
	expect_hints(t, `=== main.odin
package main

get :: proc(amount, other: int) -> int { return amount }

step :: proc() {
	value := get(«amount:»1, «other:»2)
	_ = value
}
=== ravenls.json5
{"no_such_setting": true}
`)
}

@(test)
private_types_and_shadowed_packages_are_not_inserted :: proc(t: ^testing.T) {
	expect_accepted_hints(t, `=== main.odin
 package main
 
 import "lib"
 
 public :: proc() -> lib.Public {
 	return {}
 }
 
 step :: proc() {
 	secret := lib.make_private()
 	lib := 1
 	value := public()
 }
=== lib/lib.odin
 package lib
 
 Public :: struct {}
 
 @(private)
 Private :: struct {}
 
 make_private :: proc() -> Private {
 	return {}
 }
` + TYPES_ON_IN_A_DIFF)
}

@(test)
compressed_values_of_unknown_code_get_no_type :: proc(t: ^testing.T) {
	expect_hints(t, `
package game

main :: proc() {
	a := compress_values(missing, 2)
	b := compress_values(missing(), 2)
	c := compress_values(**missing, 2)
	d := compress_values(2, missing)
	known«: [2]int» := compress_values(1, 2)
}
` + TYPES_ON)
}
