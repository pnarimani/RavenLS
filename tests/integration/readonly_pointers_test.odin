package integration_tests

import "../../src/service"
import "../../src/services/checking"
import "../testkit"
import "core:slice"
import "core:strings"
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

show :: proc(player: ^Player) {}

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

@(test)
what_a_called_procedure_of_another_package_does_decides_the_warning :: proc(t: ^testing.T) {
	client := start_indexed_server(t, `
=== game/game.odin
package game

Player :: struct {
	health: int,
}

bonus :: proc() -> int {
	return 1
}
=== main.odin
package main

import "game"

show :: proc(player: ^game.Player) -> int {
	extra := game.bonus()
	return player.health + extra
}

main :: proc() {
	hero: game.Player
	_ = show(&hero)
}
`)
	defer testkit.disconnect(client)
	expect_quick_fix(client, "Pass 'player' by value", `
=== main.odin
 package main

 import "game"

-show :: proc(pla<|>yer: ^game.Player) -> int {
+show :: proc(player: game.Player) -> int {
 	extra := game.bonus()
 	return player.health + extra
 }

 main :: proc() {
 	hero: game.Player
-	_ = show(&hero)
+	_ = show(hero)
 }
`)
}

@(test)
a_called_procedure_that_writes_or_is_half_typed_keeps_the_pointer :: proc(t: ^testing.T) {
	MAIN :: `package main

Player :: struct {
	health: int,
}

show :: proc(<|>player: ^Player) -> int {
	extra := bonus()
	return player.health + extra
}
`
	for helper in ([]string{"total: int\n\nbonus :: proc() -> int {\n\ttotal += 1\n\treturn total\n}\n", "bonus :: proc() -> int {\n\treturn missing(\n}\n"}) {
		client := start_indexed_server(t, strings.concatenate({"=== helper.odin\npackage main\n\n", helper, "=== main.odin\npackage main\n"}, context.temp_allocator))
		defer testkit.disconnect(client)
		expect_no_code_action(client, "Pass 'player' by value", MAIN)
	}
}
