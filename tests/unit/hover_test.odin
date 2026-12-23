package unit_tests

import "core:testing"

@(test)
hover_shows_the_procedure_as_its_author_wrote_it :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

Player :: struct { health: int }

heal :: proc(player: ^Player, amount := 5, times: int = 1) -> (health: int, ok: bool) #optional_ok {
	return player.health + amount * times, true
}

main :: proc() {
	player: Player
	he<|>al(&player)
}
`, "```odin\nheal :: proc(player: ^Player, amount := 5, times: int = 1) -> (health: int, ok: bool) #optional_ok\n```")
}

@(test)
hover_finds_nothing_between_declarations :: proc(t: ^testing.T) {
	expect_no_hover(t, `
package game

<|>

main :: proc() {}
`)
}
