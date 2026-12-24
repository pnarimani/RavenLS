package integration_tests

import "core:strings"
import "core:testing"

@(test)
type_definition_works_in_unfinished_code :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for line in ([]string{"player<|>", "player<|>.", "if player<|>", "heal(player<|>,", "x := []^Player{player<|>", "for enemy in player<|>.enemies"}) {
		for ending in ([]string{"", "\n}\n", "\n\theal(1)\n}\n\nstop :: proc() {}\n"}) {
			expect_type_definition(t, strings.concatenate({"package game\n\n<def|Player|> :: struct { enemies: []int }\n\nmain :: proc(player: ^Player) {\n\t", line, ending}))
		}
	}
}
