package unit_tests

import "core:testing"

@(test)
the_outline_lists_procedures_and_values :: proc(t: ^testing.T) {
	expect_symbols(t, `
package game

import "core:fmt"

MAX_HEALTH :: 100
speed: f32 = 2.5
score := 0

heal :: proc(amount: int) -> (healed: int) {
	bonus := 2
	return amount * bonus
}

area :: proc{area_circle, area_rect}
`, `
constant MAX_HEALTH: 100
variable speed: f32 = 2.5
variable score: = 0
function heal: proc(amount: int) -> (healed: int)
function area: proc{area_circle, area_rect}
`)
}
