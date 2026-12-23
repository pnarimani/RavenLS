package unit_tests

import "core:testing"

@(test)
references_skip_a_shadowing_local :: proc(t: ^testing.T) {
	expect_references(t, `
package game

<ref|speed|> := 10

move :: proc() -> int { return <ref|sp<|>eed|> * 2 }
stop :: proc() -> int { speed := 0; return speed }
`)
}

@(test)
references_to_a_local_stay_inside_its_scope :: proc(t: ^testing.T) {
	expect_references(t, `
package game

move :: proc(speed: int) -> int {
	before := speed
	{
		<ref|speed|> := before
		<ref|speed|> += 1
		before = <ref|spe<|>ed|>
	}
	return speed + before
}
`)
}

@(test)
references_to_a_parameter_include_named_arguments :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/player.odin
package game

heal :: proc(<ref|am<|>ount|>: int, times := 1) -> int { return <ref|amount|> * times }
=== main.odin
package main

import "game"

main :: proc() {
	amount := 3
	game.heal(<ref|amount|> = amount, times = 2)
}
`)
}

@(test)
references_to_a_named_result :: proc(t: ^testing.T) {
	expect_references(t, `
package game

measure :: proc() -> (<ref|width|>, height: int) {
	<ref|wid<|>th|> = 1
	return <ref|width|>, 2
}
`)
}

@(test)
references_to_a_label :: proc(t: ^testing.T) {
	expect_references(t, `
package game

search :: proc(rows: [][]int) {
	outer := 1
	<ref|outer|>: for row in rows {
		for cell in row {
			if cell == outer { continue <ref|ou<|>ter|> }
			break <ref|outer|>
		}
	}
}
`)
}

@(test)
references_to_the_variables_of_loops_and_switches :: proc(t: ^testing.T) {
	expect_references(t, `
package game

sum :: proc(values: []int) {
	for &<ref|val<|>ue|>, index in values { <ref|value|> += index }
	for value in values { _ = value }
}
`)
	expect_references(t, `
package game

Shape :: union { int, f32 }

grow :: proc(shape: Shape) {
	switch <ref|inner|> in shape {
	case int:
		_ = <ref|inner|> + 1
	case f32:
		_ = <ref|inn<|>er|> * 2
	}
}
`)
}

@(test)
references_to_a_generic_parameter :: proc(t: ^testing.T) {
	expect_references(t, `
package game

first :: proc(items: []$<ref|It<|>em|>) -> <ref|Item|> {
	copied: <ref|Item|> = items[0]
	return copied
}

last :: proc(items: []$Item) -> Item { return items[0] }
`)
}
