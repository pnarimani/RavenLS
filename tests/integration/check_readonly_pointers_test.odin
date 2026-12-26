package integration_tests

import "../testkit"
import "core:testing"

@(test)
pointer_parameters_that_are_only_read_are_reported_by_check :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, `
=== game/game.odin
package game

Player :: struct {
	health: int,
}

show :: proc(player: ^Player) -> int {
	return player.health
}

heal :: proc(player: ^Player) {
	player.health += 1
}

kept :: proc(player: ^Player) -> int {
	return player.health
}
=== app/app.odin
package app

import "../game"

run :: proc(callback: proc(player: ^game.Player) -> int) {}

main :: proc() {
	run(game.kept)
}
`, {output = `
game/game.odin:7:14: warning: 'player' is only read, so it can be passed as 'Player'
1 warning in 2 files
`, exit_code = 1})
}

@(test)
only_the_pointer_parameters_of_named_files_are_judged :: proc(t: ^testing.T) {
	project := testkit.open_checked_project(t, `
=== a.odin
package game

first :: proc(value: ^int) -> int {
	return value^
}
=== b.odin
package game

second :: proc(value: ^int) -> int {
	return value^
}
`)
	defer testkit.close_checked_project(project)
	testkit.expect_check(project, {arguments = {"a.odin"}, output = `
a.odin:3:15: warning: 'value' is only read, so it can be passed as 'int'
1 warning in 1 file
`, exit_code = 1})
}

@(test)
warnings_about_pointer_parameters_can_be_switched_off_for_check :: proc(t: ^testing.T) {
	testkit.expect_one_check(t, `
=== ravenls.json
{"warn_readonly_pointers": false}
=== game.odin
package game

first :: proc(value: ^int) -> int {
	return value^
}
`, {output = "No problems in 1 file\n"})
}
