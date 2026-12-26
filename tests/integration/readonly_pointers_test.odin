package integration_tests

import "../../src/service"
import "../../src/services/checking"
import "../testkit"
import "core:slice"
import "core:testing"

@(test)
half_typed_code_gets_no_warning_about_its_pointer_parameters :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(`
=== main.odin
package main

Player :: struct {
	health: int,
}

show :: proc(player: ^Player) {}

heal :: proc(player: ^Player) {
}
`)
	testing.expect_value(t, problem, "")
	options := testkit.with_index(testkit.default_options())
	options.services = slice.concatenate([][]service.Service{options.services, {checking.SERVICE}}, context.temp_allocator)
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package main\n\nPlayer :: struct {\n\thealth: int,\n}\n\nshow :: proc(player: ^Player) {}\n\nheal :: proc(player: ^Player) {\n}\n")
	testkit.change_document(client, "main.odin", "package main\n\nPlayer :: struct {\n\thealth: int,\n}\n\nshow :: proc(player: ^Player) {}\n\nheal :: proc(player: ^Player) {\n\tplayer.health = \n}\n")
	expect_diagnostics(client, `
=== main.odin
package main

Player :: struct {
	health: int,
}

show :: proc(<warning: passed as 'Player'|player: ^Player|>) {}

heal :: proc(player: ^Player) {
	player.health = 
<error: |}|>
`)
}

@(test)
a_pointer_parameter_is_passed_by_value_in_files_that_are_not_open :: proc(t: ^testing.T) {
	client := start_indexed_server(t, `
=== game/game.odin
package game

Player :: struct {
	health: int,
}

show :: proc(player: ^Player) -> int {
	return player^.health
}
=== main.odin
package main

import "game"

main :: proc() {
	players: [dynamic]^game.Player
	_ = game.show(players[0])
}
`)
	defer testkit.disconnect(client)
	expect_quick_fix(client, "Pass 'player' by value", `
=== game/game.odin
 package game

 Player :: struct {
 	health: int,
 }

-show :: proc(pla<|>yer: ^Player) -> int {
-	return player^.health
+show :: proc(player: Player) -> int {
+	return player.health
 }
=== main.odin
 package main

 import "game"

 main :: proc() {
 	players: [dynamic]^game.Player
-	_ = game.show(players[0])
+	_ = game.show(players[0]^)
 }
`)
}
