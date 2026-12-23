package unit_tests

import "core:testing"

@(test)
signature_help_follows_the_arguments :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

heal :: proc(name: string, amount: int = 1) -> bool { return true }

main :: proc() { heal(<|>) }
`, "heal(<|name: string|>, amount: int = 1) -> bool")
	expect_signatures(t, `
package game

heal :: proc(name: string, amount: int = 1) -> bool { return true }

main :: proc() { heal("a, b"<|>, 2) }
`, "heal(<|name: string|>, amount: int = 1) -> bool")
	expect_signatures(t, `
package game

heal :: proc(name: string, amount: int = 1) -> bool { return true }

main :: proc() { heal("a", <|>) }
`, "heal(name: string, <|amount: int = 1|>) -> bool")
	expect_signatures(t, `
package game

heal :: proc(name: string, amount: int = 1) -> bool { return true }

main :: proc() { heal("a", 2, <|>) }
`, "heal(name: string, amount: int = 1) -> bool")
}

@(test)
signature_help_counts_names_that_share_a_type :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

move :: proc(x, y: f32) {}

main :: proc() { move(1, <|>) }
`, "move(x: f32, <|y: f32|>)")
}

@(test)
signature_help_understands_named_arguments :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

heal :: proc(name: string, amount := 1, silent := false) {}

main :: proc() { heal(silent = tr<|>ue, name = "a") }
`, "heal(name: string, amount := 1, <|silent := false|>)")
	expect_signatures(t, `
package game

heal :: proc(name: string, amount := 1, silent := false) {}

main :: proc() { heal(silent = true, na<|>me = "a") }
`, "heal(<|name: string|>, amount := 1, silent := false)")
	expect_signatures(t, `
package game

heal :: proc(name: string, amount := 1, silent := false) {}

main :: proc() { heal("a", silent = <|>
`, "heal(name: string, amount := 1, <|silent := false|>)")
	expect_signatures(t, `
package game

heal :: proc(name: string, amount := 1, silent := false) {}

main :: proc() { heal(name = "a", <|>) }
`, "heal(name: string, amount := 1, silent := false)")
}

@(test)
signature_help_stays_on_a_variadic_parameter :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

log :: proc(format: string, values: ..any) {}

main :: proc() { log("a", 1, 2, 3<|>) }
`, "log(format: string, <|values: ..any|>)")
}

@(test)
signature_help_shows_the_innermost_call :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

outer :: proc(a, b: int) -> int { return 1 }
inner :: proc(c, d: int) -> int { return 1 }

main :: proc() { outer(1, inner(1, <|>)) }
`, "inner(c: int, <|d: int|>) -> int")
	expect_signatures(t, `
package game

outer :: proc(a, b: int) -> int { return 1 }
inner :: proc(c, d: int) -> int { return 1 }

main :: proc() { outer(1, inner(1, 2)<|>) }
`, "outer(a: int, <|b: int|>) -> int")
	expect_signatures(t, `
package game

outer :: proc(a, b: int) -> int { return 1 }

main :: proc() { outer(1, (2 + <|>)) }
`, "outer(a: int, <|b: int|>) -> int")
}

@(test)
signature_help_expands_calls_with_several_results :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

pair :: proc() -> (int, int) { return 1, 2 }
take :: proc(a, b, c: int) {}

main :: proc() { take(pair(), <|>) }
`, "take(a: int, b: int, <|c: int|>)")
}

@(test)
signature_help_works_for_procedure_values_and_fields :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

main :: proc() {
	callback: proc(amount: int) -> bool
	callback(<|>)
}
`, "callback(<|amount: int|>) -> bool")
	expect_signatures(t, `
package game

Player :: struct { on_hit: proc(damage: int, critical: bool) }

main :: proc(players: []Player) { players[0].on_hit(1, <|>) }
`, "on_hit(damage: int, <|critical: bool|>)")
	expect_signatures(t, `
package game

handlers: [4]proc(code: int)

main :: proc() { handlers[2](<|>) }
`, "proc(<|code: int|>)")
}

@(test)
signature_help_skips_the_receiver_of_an_arrow_call :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

Player :: struct { hit: proc(self: ^Player, damage: int, critical: bool) }

main :: proc(player: ^Player) { player->hit(<|>) }
`, "hit(self: ^Player, <|damage: int|>, critical: bool)")
	expect_signatures(t, `
package game

Player :: struct { hit: proc(self: ^Player, damage: int, critical: bool) }

main :: proc(player: ^Player) { player->hit(1, <|>
`, "hit(self: ^Player, damage: int, <|critical: bool|>)")
}

@(test)
signature_help_fills_in_generic_types :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

put :: proc(items: ^[dynamic]$T, item: T) {}

main :: proc() {
	names: [dynamic]string
	put(&names, <|>)
}
`, "put(items: ^[dynamic]string, <|item: string|>)")
	expect_signatures(t, `
package game

put :: proc(items: ^[dynamic]$T, item: T) {}

main :: proc() { put(<|>) }
`, "put(<|items: ^[dynamic]$T|>, item: T)")
}

@(test)
signature_help_shows_the_parameters_of_generic_types :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

Table :: struct($Key, $Value: typeid, $SIZE: int) { keys: [SIZE]Key }

scores: Table(string, <|>)
`, "Table($Key: typeid, <|$Value: typeid|>, $SIZE: int)")
	expect_signatures(t, `
package game

Maybe_Error :: union($T: typeid) { T }

main :: proc() { x: Maybe_Error(<|>
`, "Maybe_Error(<|$T: typeid|>)")
}

@(test)
signature_help_shows_builtins_and_directives :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

main :: proc() { clamp(1, <|>) }
`, "clamp(value: T, <|minimum: T|>, maximum: T) -> T")
	expect_signatures(t, `
package game

DEBUG :: #config(DEBUG, <|>)
`, "#config(name, <|default|>)")
}

@(test)
signature_help_shows_the_fields_of_a_struct_literal :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

Player :: struct { name: string, health: int }

player := Player{"a", <|>}
`, "Player{name: string, <|health: int|>}")
	expect_signatures(t, `
package game

Player :: struct { name: string, health: int }
heal :: proc(player: Player) {}

main :: proc() { heal({health = <|>}) }
`, "Player{name: string, <|health: int|>}")
	expect_signatures(t, `
package game

sum :: proc(values: []int) {}

main :: proc() { sum({1, <|>}) }
`, "sum(<|values: []int|>)")
}

OVERLOADS :: `
package game

area_circle :: proc(radius: f32) -> f32 { return radius }
area_rect :: proc(width, height: int) -> int { return width * height }
area_text :: proc(text: string, scale: f32) -> int { return 1 }
area :: proc{area_circle, area_rect, area_text}

main :: proc() {
	`

@(test)
signature_help_lists_every_overload_and_selects_the_best :: proc(t: ^testing.T) {
	expect_signatures(t, OVERLOADS + `area("a", <|>)
}`, `
  area_circle(radius: f32) -> f32
  area_rect(width: int, <|height: int|>) -> int
> area_text(text: string, <|scale: f32|>) -> int`)
}

@(test)
signature_help_updates_the_best_overload_as_arguments_are_typed :: proc(t: ^testing.T) {
	expect_signatures(t, OVERLOADS + `area(2.5<|>)
}`, `
> area_circle(<|radius: f32|>) -> f32
  area_rect(<|width: int|>, height: int) -> int
  area_text(<|text: string|>, scale: f32) -> int`)
	expect_signatures(t, OVERLOADS + `area(2, <|>
}`, `
  area_circle(radius: f32) -> f32
> area_rect(width: int, <|height: int|>) -> int
  area_text(text: string, <|scale: f32|>) -> int`)
}

@(test)
signature_help_keeps_the_order_of_overloads_that_fit_equally :: proc(t: ^testing.T) {
	expect_signatures(t, OVERLOADS + `area(<|>)
}`, `
> area_circle(<|radius: f32|>) -> f32
  area_rect(<|width: int|>, height: int) -> int
  area_text(<|text: string|>, scale: f32) -> int`)
	expect_signatures(t, `
package game

open_size :: proc(width: int, height := 3) {}
open_depth :: proc(width: int, depth: int) {}
open :: proc{open_depth, open_size}

main :: proc() { open(1, <|>) }
`, `
> open_depth(width: int, <|depth: int|>)
  open_size(width: int, <|height := 3|>)`)
}

@(test)
signature_help_works_in_unclosed_calls :: proc(t: ^testing.T) {
	expect_signatures(t, OVERLOADS + `area("a", <|>
	print("b")
	x := 1
}
`, `
  area_circle(radius: f32) -> f32
  area_rect(width: int, <|height: int|>) -> int
> area_text(text: string, <|scale: f32|>) -> int`)
	expect_signatures(t, `
package game

heal :: proc(name: string, amount: int) {}

main :: proc() {
	if heal("a", <|> {
	}
}
`, "heal(name: string, <|amount: int|>)")
	expect_signatures(t, `
package game

heal :: proc(name: string, amount: int) {}

main :: proc() {
	heal(
		"a",
		<|>
`, "heal(name: string, <|amount: int|>)")
}

@(test)
signature_help_disappears_outside_of_a_call :: proc(t: ^testing.T) {
	expect_no_signatures(t, `
package game

heal :: proc(amount: int) {}

main :: proc() { heal(1)<|> }
`)
	expect_no_signatures(t, `
package game

heal :: proc(amount: int) {}

main :: proc() { he<|>al(1) }
`)
	expect_no_signatures(t, `
package game

run :: proc(body: proc()) {}

main :: proc() { run(proc() { <|> }) }
`)
	expect_no_signatures(t, `
package game

main :: proc() { x := f32(<|>) }
`)
	expect_no_signatures(t, `
package game

heal :: proc(amount: int<|>) {}
`)
}

@(test)
signature_help_shows_the_comment_of_a_procedure :: proc(t: ^testing.T) {
	expect_signature_documentation(t, `
package game

// Gives health back.
heal :: proc(amount: int) {}

main :: proc() { heal(<|>) }
`, "Gives health back.")
}

@(test)
signatures_keep_the_tag_in_front_of_a_type :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

add :: proc(lanes: #simd[4]$T, points: #soa[]int) {}

main :: proc() { add(<|>) }
`, "add(<|lanes: #simd[4]$T|>, points: #soa[]int)")
}

@(test)
signature_help_stays_in_the_last_statement_of_a_case :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

heal :: proc(name: string, amount: int) {}

main :: proc(count: int) {
	switch count {
	case 1:
		heal("a", <|>
	}
}
`, "heal(name: string, <|amount: int|>)")
	expect_signatures(t, `
package game

heal :: proc(name: string, amount: int) {}

main :: proc(count: int) {
	switch count {
	case 1:
		heal("a",   <|>
	case 2:
		return
	}
}
`, "heal(name: string, <|amount: int|>)")
	expect_no_signatures(t, `
package game

heal :: proc(name: string, amount: int) {}

main :: proc(count: int) {
	switch count {
	case 1:
		heal("a", 1)
		<|>
	}
}
`)
}

@(test)
signature_help_marks_parameters_behind_other_alphabets :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

heal :: proc(größe := "👾é", amount: int) {}

main :: proc() { heal("a", <|>) }
`, "heal(größe := \"👾é\", <|amount: int|>)")
}

@(test)
signature_help_prefers_the_overload_with_a_parameter_for_the_argument :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

open_name :: proc(name: string) {}
open_size :: proc(name: string, size: int) {}
open :: proc{open_name, open_size}

main :: proc() { open("a", <|>) }
`, `
  open_name(name: string)
> open_size(name: string, <|size: int|>)`)
}

@(test)
signature_help_prefers_the_overload_that_is_not_generic :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

show_any :: proc(value: $T, width: int) {}
show_int :: proc(value: int, width: int) {}
show :: proc{show_any, show_int}

main :: proc() {
	value: int
	show(value, <|>)
}
`, `
  show_any(value: int, <|width: int|>)
> show_int(value: int, <|width: int|>)`)
	expect_signatures(t, `
package game

show_any :: proc(value: $T, width: int) {}
show_int :: proc(value: int, width: int) {}
show :: proc{show_any, show_int}

main :: proc() {
	value: int
	show(value, 1<|>)
}
`, `
  show_any(value: int, <|width: int|>)
> show_int(value: int, <|width: int|>)`)
}

@(test)
signature_help_ignores_later_lines_in_an_unclosed_call :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

open_name :: proc(name: string) {}
open_size :: proc(name: string, size: int) {}
open :: proc{open_name, open_size}
other: int

main :: proc() {
	open("a"<|>,
	other
}
`, `
> open_name(<|name: string|>)
  open_size(<|name: string|>, size: int)`)
}

@(test)
signature_help_marks_nothing_for_a_name_that_is_unknown :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

heal :: proc(name: string, amount: int) {}

main :: proc() { heal(amount = 1, <|>) }
`, "heal(name: string, amount: int)")
}

@(test)
signature_help_lists_only_direct_fields_of_a_literal :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

Base :: struct { id: int }
Player :: struct { using base: Base, health: int }

player := Player{{}, <|>}
`, "Player{base: Base, <|health: int|>}")
}

@(test)
signature_help_marks_no_field_after_named_ones :: proc(t: ^testing.T) {
	expect_signatures(t, `
package game

Player :: struct { name: string, health: int }

player := Player{name = "a", <|>}
`, "Player{name: string, health: int}")
}
