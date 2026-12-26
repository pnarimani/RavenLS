package e2e_tests

import "../testkit"
import "core:testing"

@(test)
read_only_pointer_parameters_are_shown_and_fixed :: proc(t: ^testing.T) {
	client := start_server(t, `
=== main.odin
package main

Player :: struct {
	health: int,
}

show :: proc(player: ^Player) -> int {
	return player.health
}

main :: proc() {
	hero: Player
	_ = show(&hero)
}
`)
	defer stop_server(client)
	expect_diagnostics(client, `
=== main.odin
package main

Player :: struct {
	health: int,
}

show :: proc(<warning: passed as 'Player'|player: ^Player|>) -> int {
	return player.health
}

main :: proc() {
	hero: Player
	_ = show(&hero)
}
`)
	expect_quick_fix(client, "Pass 'player' by value", `
=== main.odin
 package main

 Player :: struct {
 	health: int,
 }

-show :: proc(pla<|>yer: ^Player) -> int {
+show :: proc(player: Player) -> int {
 	return player.health
 }

 main :: proc() {
 	hero: Player
-	_ = show(&hero)
+	_ = show(hero)
 }
`, solves = "passed as 'Player'")
}

@(test)
a_warning_about_a_pointer_parameter_follows_edits_in_other_files :: proc(t: ^testing.T) {
	client := start_server(t, `
=== main.odin
package main

Player :: struct {
	health: int,
}

show :: proc(player: ^Player) {}
=== use.odin
package main

use :: proc() {
}
`)
	defer stop_server(client)
	testkit.open_document(client, "main.odin", "package main\n\nPlayer :: struct {\n\thealth: int,\n}\n\nshow :: proc(player: ^Player) {}\n")
	expect_diagnostics(client, `
=== main.odin
package main

Player :: struct {
	health: int,
}

show :: proc(<warning: passed as 'Player'|player: ^Player|>) {}
`)
	testkit.open_document(client, "use.odin", "package main\n\nuse :: proc() {\n}\n")
	testkit.change_document(client, "use.odin", "package main\n\nuse :: proc() {\n\tcallback := show\n\tcallback(nil)\n}\n")
	expect_no_diagnostics(client, `
=== main.odin
package main

Player :: struct {
	health: int,
}

show :: proc(player: ^Player) {}
`)
}

@(test)
a_called_procedure_that_starts_to_write_takes_the_warning_away :: proc(t: ^testing.T) {
	client := start_server(t, `
=== main.odin
package main

Player :: struct {
	health: int,
}

show :: proc(player: ^Player) -> int {
	extra := bonus()
	return player.health + extra
}
=== helper.odin
package main

bonus :: proc() -> int {
	return 1
}
`)
	defer stop_server(client)
	testkit.open_document(client, "main.odin", "package main\n\nPlayer :: struct {\n\thealth: int,\n}\n\nshow :: proc(player: ^Player) -> int {\n\textra := bonus()\n\treturn player.health + extra\n}\n")
	expect_diagnostics(client, `
=== main.odin
package main

Player :: struct {
	health: int,
}

show :: proc(<warning: passed as 'Player'|player: ^Player|>) -> int {
	extra := bonus()
	return player.health + extra
}
`)
	testkit.open_document(client, "helper.odin", "package main\n\nbonus :: proc() -> int {\n\treturn 1\n}\n")
	testkit.change_document(client, "helper.odin", "package main\n\ntotal: int\n\nbonus :: proc() -> int {\n\ttotal += 1\n\treturn total\n}\n")
	expect_no_diagnostics(client, `
=== main.odin
package main

Player :: struct {
	health: int,
}

show :: proc(player: ^Player) -> int {
	extra := bonus()
	return player.health + extra
}
`)
}

@(test)
warnings_about_pointer_parameters_can_be_switched_off :: proc(t: ^testing.T) {
	client := start_server(t, `
=== main.odin
package main

show :: proc(value: ^int) {}
=== ravenls.json
{"warn_readonly_pointers": false}
`)
	defer stop_server(client)
	expect_no_diagnostics(client, `
=== main.odin
package main

show :: proc(value: ^int) {}
`)
}
