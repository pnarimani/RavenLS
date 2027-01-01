package unit_tests

import "core:testing"

@(test)
long_lines_stay_whole_by_default :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

spawn_a_player_with_a_long_name :: proc(name_of_the_player: string, health_of_the_player: int, position_of_the_player: [2]f32, speed: f32) {
}
`)
}

@(test)
lines_over_the_width_put_every_element_on_its_own_line :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

-spawn :: proc(name: string, health: int, position: [2]f32) -> ^Player {
-	return create(Player{name = name, health = health}, position, allocator)
+spawn :: proc(
+	name: string,
+	health: int,
+	position: [2]f32,
+) -> ^Player {
+	return create(
+		Player{name = name, health = health},
+		position,
+		allocator,
+	)
 }
=== ravenls.json5
 {"format": {"line_width": 50}}
`)
}

@(test)
lists_that_are_still_too_long_are_broken_again :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

 main :: proc() {
-	add(Player{name = "first", health = 100}, 2)
+	add(
+		Player{
+			name = "first",
+			health = 100,
+		},
+		2,
+	)
 }
=== ravenls.json5
 {"format": {"line_width": 30}}
`)
}

@(test)
lines_without_a_list_and_tables_stay_whole :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
=== main.odin
package game

message := "a text that is longer than the line"
total := first_number + second_number * third
heal(player) // a comment does not count here

table := [?][3]int{
	{100000000, 200000000, 300000000},
	{400000000, 500000000, 600000000},
}
=== ravenls.json5
{"format": {"line_width": 30}}
`)
}

@(test)
names_that_share_a_type_stay_on_one_line :: proc(t: ^testing.T) {
	expect_formatting(t, `
=== main.odin
 package game

-merge :: proc(first, second: $T/[]$E, count: int) -> (low, high: int, ok: bool) {
+merge :: proc(
+	first, second: $T/[]$E,
+	count: int,
+) -> (low, high: int, ok: bool) {
 }

-Vector :: struct {x, y, z: f32, length_of_the_vector: f32}
+Vector :: struct {
+	x, y, z: f32,
+	length_of_the_vector: f32,
+}
=== ravenls.json5
 {"format": {"line_width": 30}}
`)
	expect_formatting(t, `
=== main.odin
 package game

 main :: proc() {
-	spawn(first, is_alive ? second : third)
+	spawn(
+		first,
+		is_alive ? second : third,
+	)
 }
=== ravenls.json5
 {"format": {"line_width": 30}}
`)
}
