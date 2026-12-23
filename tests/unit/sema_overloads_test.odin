package unit_tests

import "core:testing"

@(test)
overloads_are_chosen_by_argument_types :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: circle|area_circle|> :: proc(radius: f32) -> f32 { return radius }
<def: rect|area_rect|> :: proc(width, height: int) -> int { return width * height }
<def: text|area_text|> :: proc(text: string) -> string { return text }
area :: proc{area_circle, area_rect, area_text}

main :: proc() {
	<type: int|<ref: rect|area|>(2, 3)|>
	<type: f32|<ref: circle|area|>(2.5)|>
	<type: f32|<ref: circle|area|>(2)|>
	<type: string|<ref: text|area|>("x")|>
}
`)
}

@(test)
overloads_understand_names_defaults_and_variadics :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: size|open_size|> :: proc(width: int, height := 3) {}
<def: many|open_many|> :: proc(title: string, rest: ..int) {}
<def: depth|open_depth|> :: proc(width: int, depth: int) {}
open :: proc{open_size, open_many, open_depth}

main :: proc() {
	<ref: size|open|>(1)
	<ref: size|open|>(1, height = 2)
	<ref: depth|open|>(1, depth = 2)
	<ref: depth|open|>(depth = 1, width = 2)
	<ref: many|open|>("a", 1, 2, 3)
	<ref: many|open|>("a", ..[]int{1})
	<candidates: Ambiguous open_size, open_depth|open(1, 2)|>
}
`)
}

@(test)
overloads_prefer_exact_and_untyped_defaults_over_conversions :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: any|take_any|> :: proc(x: any) {}
<def: int|take_int|> :: proc(x: int) {}
<def: i64|take_i64|> :: proc(x: i64) {}
<def: float|take_float|> :: proc(x: f64) {}
<def: raw|take_raw|> :: proc(x: rawptr) {}
<def: pointer|take_pointer|> :: proc(x: ^int) {}
Shape :: union { bool, string }
<def: shape|take_shape|> :: proc(x: Shape) {}
take :: proc{take_any, take_int, take_i64, take_float, take_raw, take_pointer, take_shape}

main :: proc() {
	number := 1
	wide := i64(1)
	byte_ := u8(1)
	<ref: int|take|>(1)
	<ref: int|take|>(number)
	<ref: i64|take|>(wide)
	<ref: any|take|>(byte_)
	<ref: float|take|>(1.5)
	<ref: pointer|take|>(&number)
	<ref: raw|take|>(&wide)
	<ref: shape|take|>("text")
}
`)
}

@(test)
overloads_consider_generics_and_where_clauses :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

import "base:intrinsics"

<def: slice|count_slice|> :: proc(items: []$E) -> int { return 1 }
<def: map|count_map|> :: proc(items: map[$K]$V) -> K { return {} }
<def: float|count_float|> :: proc(x: $T) -> T where intrinsics.type_is_float(T) { return x }
<def: integer|count_integer|> :: proc(x: $T) -> T where intrinsics.type_is_integer(T) { return x }
<def: exact|count_exact|> :: proc(x: u8) -> bool { return true }
count :: proc{count_slice, count_map, count_float, count_integer, count_exact}

main :: proc() {
	<type: int|<ref: slice|count|>([]string{})|>
	<type: string|<ref: map|count|>(map[string]int{})|>
	<type: f32|<ref: float|count|>(f32(1))|>
	<type: i32|<ref: integer|count|>(i32(1))|>
	<type: bool|<ref: exact|count|>(u8(1))|>
}
`)
}

@(test)
overloads_in_other_packages_and_nested_groups_resolve :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== main.odin
package game

import "shapes"

main :: proc() {
	<type: int|shapes.<ref|area|>(1, 2)|>
}
=== shapes/shapes.odin
package shapes

circle :: proc(radius: f32) -> f32 { return radius }
<def|rect|> :: proc(width, height: int) -> int { return 1 }
square :: proc(side: string) -> string { return side }
boxes :: proc{rect, square}
area :: proc{circle, boxes}
`)
}

@(test)
unfinished_calls_rank_the_candidates :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

spawn_at :: proc(x, y: int) {}
spawn_named :: proc(name: string, health: int) {}
spawn_all :: proc() {}
spawn :: proc{spawn_at, spawn_named, spawn_all}

main :: proc() {
	<candidates: Selected spawn_named|spawn("a", )|>
	<candidates: Selected spawn_at|spawn(1, )|>
	<candidates: None spawn_at, spawn_named, spawn_all|spawn(1.5, 2, 3)|>
	<candidates: Selected spawn_all|spawn()|>
}
`)
}

@(test)
the_closest_ancestor_wins :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Node :: struct { id: int }
Shape :: struct { using node: Node }
Circle :: struct { using shape: Shape }

on_node :: proc(node: ^Node) -> int { return 0 }
on_shape :: proc(shape: ^Shape) -> f32 { return 0 }
on :: proc { on_node, on_shape }

main :: proc(circle: ^Circle) {
	<type: f32|on(circle)|>
}
`)
}

@(test)
absolute_values_of_complex_numbers_are_real :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc(point: complex128) {
	<type: f64|abs(point)|>
}
`)
}

@(test)
procedures_with_generic_parameters_fit_as_arguments :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

is_less :: proc(a, b: $T) -> bool { return a < b }
is_ready :: proc(a: $T) -> bool { return true }
double :: proc(value: int) -> int { return value * 2 }

sort_to :: proc(items: []int, target: []int) -> string { return "" }
sort_by :: proc(items: []int, less: proc(a, b: int) -> bool) -> int { return 1 }
sort_if :: proc(items: []int, filter: proc(a: int) -> bool) -> rune { return 'a' }
sort :: proc{sort_to, sort_by, sort_if}

merge_all :: proc(value: int, merge: proc(value: $T, other: T) -> T) -> bool { return true }
apply_to :: proc(value: int, change: proc(value: $T) -> T) -> f32 { return 1 }
apply :: proc{merge_all, apply_to}

main :: proc() {
	<type: int|sort({1}, is_less)|>
	<type: rune|sort({1}, is_ready)|>
	<type: f32|apply(1, double)|>
}
`)
}

@(test)
a_group_with_one_member_means_that_member_even_if_the_call_is_wrong :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: one|open_file|> :: proc(handle: int) -> bool { return true }
open :: proc{open_file}

main :: proc() {
	<type: bool|<ref: one|open|>("path")|>
}
`)
}
