package unit_tests

import "../testkit"
import "core:testing"

@(private = "file")
PASS_PLAYER :: "Pass 'player' by value"

@(test)
passing_by_value_changes_the_procedure_and_every_call :: proc(t: ^testing.T) {
	testkit.expect_quick_fix(t, PASS_PLAYER, `
=== game/game.odin
 package game

 Player :: struct {
 	health: int,
 }

-show :: proc(pla<|>yer: ^Player) -> int {
-	copied := player^
-	return copied.health + player.health + (player^).health
+show :: proc(player: Player) -> int {
+	copied := player
+	return copied.health + player.health + (player).health
 }

 team: [2]Player

 run :: proc(other: ^Player) {
 	mine: Player
-	_ = show(&mine) + show(player = &team[1])
-	_ = show(other)
-	_ = show(&Player{health = 1})
+	_ = show(mine) + show(player = team[1])
+	_ = show(other^)
+	_ = show(Player{health = 1})
 }
=== main.odin
 package main

 import "game"

 main :: proc() {
 	players: []^game.Player
-	_ = game.show(players[0])
-	_ = game.show(cast(^game.Player)players[0])
+	_ = game.show(players[0]^)
+	_ = game.show((cast(^game.Player)players[0])^)
 }
`, is_indexed = true)
}

@(test)
passing_by_value_splits_names_that_share_a_type :: proc(t: ^testing.T) {
	testkit.expect_quick_fix(t, PASS_PLAYER, `
 package game

 Player :: struct {
 	health: int,
 }

-copy_health :: proc(to, <|>player, spare: ^Player) {
+copy_health :: proc(to: ^Player, player: Player, spare: ^Player) {
 	store(to, player.health)
 	store(spare, 0)
 }

 store :: proc(player: ^Player, health: int) {
 	player.health = health
 }

 run :: proc() {
 	a, b, c: Player
-	copy_health(&a, &b, &c)
+	copy_health(&a, b, &c)
 }
`, is_indexed = true)
}

@(test)
passing_by_value_reaches_the_calls_of_a_group :: proc(t: ^testing.T) {
	testkit.expect_quick_fix(t, PASS_PLAYER, `
 package game

 Player :: struct {
 	health: int,
 }

 health_of :: proc{health_of_player, health_of_number}

-health_of_player :: proc(<|>player: ^Player) -> int {
+health_of_player :: proc(player: Player) -> int {
 	return player.health
 }

 health_of_number :: proc(number: int) -> int {
 	return number
 }

 run :: proc() {
 	player: Player
-	_ = health_of(&player) + health_of(1)
+	_ = health_of(player) + health_of(1)
 }
`, is_indexed = true)
}

@(test)
passing_by_value_is_refused_when_it_could_change_the_meaning :: proc(t: ^testing.T) {
	PLAYER :: `
package game

Player :: struct {
	health: int,
}
`
	testkit.expect_refused_quick_fix(t, PASS_PLAYER, "a call passes 'nil'", PLAYER + `
show :: proc(<|>player: ^Player) {}

run :: proc() {
	show(nil)
}
`, is_indexed = true)
	testkit.expect_refused_quick_fix(t, PASS_PLAYER, "the procedure writes to something that the argument could be", PLAYER + `
heal :: proc(<|>player: ^Player, other: ^Player) -> int {
	other.health = 10
	return player.health
}

run :: proc() {
	mine: Player
	_ = heal(&mine, &mine)
}
`, is_indexed = true)
	testkit.expect_refused_quick_fix(t, PASS_PLAYER, "the procedure writes to something that the argument could be", PLAYER + `
current: Player

heal :: proc(<|>player: ^Player) -> int {
	current.health = 10
	return player.health
}

run :: proc() {
	_ = heal(&current)
}
`, is_indexed = true)
	testkit.expect_refused_quick_fix(t, PASS_PLAYER, "an argument is not a pointer to the type of the parameter", PLAYER + `
show :: proc(<|>player: ^Player) {}

run :: proc(data: rawptr) {
	show(data)
}
`, is_indexed = true)
	testkit.expect_refused_quick_fix(t, PASS_PLAYER, "the address of a map entry, which may be nil", PLAYER + `
show :: proc(<|>player: ^Player) {}

run :: proc(players: map[int]Player) {
	players := players
	show(&players[0])
}
`, is_indexed = true)
	testkit.expect_refused_quick_fix(t, PASS_PLAYER, "two members of a procedure group would take the same arguments", PLAYER + `
show :: proc{show_pointer, show_value}

show_pointer :: proc(<|>player: ^Player) {}

show_value :: proc(player: Player) {}
`, is_indexed = true)
}

@(test)
passing_by_value_is_only_offered_with_the_warning :: proc(t: ^testing.T) {
	testkit.expect_no_code_action(t, PASS_PLAYER, `
package game

Player :: struct {
	health: int,
}

heal :: proc(<|>player: ^Player) {
	player.health = 1
}
`)
	testkit.expect_no_code_action(t, PASS_PLAYER, `
=== ravenls.json
{"warn_readonly_pointers": false}
=== game.odin
package game

Player :: struct {
	health: int,
}

show :: proc(<|>player: ^Player) {}
`)
}
