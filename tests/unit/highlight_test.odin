package unit_tests

import "core:testing"

@(test)
highlights_tell_reads_from_writes :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

main :: proc() {
	<write|score|> := 1
	<write|score|> = 2
	<write|score|> += <read|sc<|>ore|> * 2
	print(<read|score|>)
	change(&<write|score|>)
}
`)
}

@(test)
highlights_follow_assignments_into_members_and_elements :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

Player :: struct { <write|health|>: int }

main :: proc(player: ^Player) {
	player.<write|hea<|>lth|> = 1
	other := Player{<write|health|> = player.<read|health|>}
}
`)
	expect_highlights(t, `
package game

Player :: struct { health: int }

main :: proc(<write|pla<|>yer|>: ^Player) {
	<read|player|>.health = 1
	<read|player|>^ = {}
}
`)
	expect_highlights(t, `
package game

main :: proc() {
	<write|counts|>: [4]int
	<write|cou<|>nts|>[0] = <read|counts|>[1]
}
`)
}

@(test)
highlights_ignore_other_names_with_the_same_text :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

amount := 1

heal :: proc(<write|amo<|>unt|>: int) {
	// amount
	text := "amount"
	print(<read|amount|>)
	{
		amount := 3
		print(amount)
	}
}

main :: proc() {
	heal(<write|amount|> = amount)
}
`)
}

@(test)
highlights_find_the_name_of_an_argument_in_other_procedures :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

heal :: proc(<write|amo<|>unt|>: int) { print(<read|amount|>) }

main :: proc(amount: int) {
	heal(<write|amount|> = 1)
	print(amount == 2)
}
`)
}

@(test)
highlights_mark_types_and_procedures_as_text :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

<text|Player|> :: struct { next: ^<text|Player|> }

create :: proc() -> <text|Pla<|>yer|> { return <text|Player|>{} }
`)
	expect_highlights(t, `
package game

import "core:<text|strings|>"

main :: proc() {
	<text|str<|>ings|>.to_upper("a")
	<text|strings|>.to_lower("strings")
}
`)
}

@(test)
highlights_start_from_an_import :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

import "core:<text|str<|>ings|>"

main :: proc() { <text|strings|>.to_upper("a") }
`)
	expect_highlights(t, `
package game

import <text|text|> "core:strings"

main :: proc() { <text|te<|>xt|>.to_upper("a") }
`)
}

@(test)
highlights_join_the_calls_of_a_group :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

area_circle :: proc(radius: f32) {}
area_rect :: proc(width, height: int) {}
<text|area|> :: proc{area_circle, area_rect}

main :: proc() {
	<text|area|>(2.5)
	<text|ar<|>ea|>(2, 3)
}
`)
	expect_highlights(t, `
package game

area_circle :: proc(radius: f32) {}
<text|area_<|>rect|> :: proc(width, height: int) {}
area :: proc{area_circle, <text|area_rect|>}

main :: proc() { area(2, 3) }
`)
}

@(test)
highlights_follow_loop_variables_labels_and_results :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

main :: proc(items: []int) {
	for <write|item|> in items { print(<read|it<|>em|>) }
}
`)
	expect_highlights(t, `
package game

main :: proc() {
	<text|outer|>: for { for { break <text|out<|>er|> } }
}
`)
	expect_highlights(t, `
package game

find :: proc() -> (<write|ok|>: bool) {
	<write|o<|>k|> = true
	return <read|ok|>
}
`)
}

@(test)
highlights_follow_names_from_using :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

Entity :: struct { <write|health|>: int }
Player :: struct { using entity: Entity }

main :: proc(using player: ^Player) {
	<write|hea<|>lth|> -= 1
	print(player.<read|health|>, player.entity.<read|health|>)
}
`)
}

@(test)
highlights_need_a_name :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

main :: proc() { print(1<|>2) }
`)
	expect_highlights(t, `
package game

main :: proc() { print(unkn<|>own, unknown) }
`)
}

@(test)
highlights_skip_an_import_without_a_name :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

import "<|>../shapes*/
`)
}

@(test)
highlights_mark_the_receiver_of_an_arrow_call_once :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

Button :: struct { press: proc(button: ^Button) }

main :: proc(<write|bu<|>tton|>: Button) { <read|button|>.press->call(); <read|button|>->press() }
`)
}

@(test)
highlights_see_writes_through_indices_and_parentheses :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

main :: proc() {
	<write|scores|>: [4]int
	(<write|sco<|>res|>)[0] = 1
	<write|scores|>[1] += -<read|scores|>[0]
	print(-<read|scores|>, (<read|scores|>), &<write|scores|>[1])
}
`)
	expect_highlights(t, `
package game

main :: proc() {
	scores: [4]int
	<write|index|> := 1
	scores[<read|in<|>dex|>] = 2
	scores[-<read|index|>].x = 3
}
`)
	expect_highlights(t, `
package game

main :: proc() {
	<write|gr<|>id|>: matrix[2, 2]f32
	column := 1
	<write|grid|>[0, column] = 3
	print(<read|grid|>[0, 1])
}
`)
}

@(test)
highlights_read_the_keys_of_a_map :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

main :: proc() {
	<write|na<|>me|> := "a"
	print(map[string]int{<read|name|> = 1})
}
`)
}

@(test)
highlights_ignore_values_next_to_equal_signs_in_other_procedures :: proc(t: ^testing.T) {
	expect_highlights(t, `
package game

heal :: proc(<write|amo<|>unt|>: int) -> int { return <read|amount|> }

main :: proc() {
	amount := 1
	amount = 2
	print(heal(<write|amount|> = amount), amount == 2, amount)
}
`)
}
