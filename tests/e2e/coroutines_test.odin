package e2e_tests

import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
with_library :: proc(code: string) -> string {
	return strings.concatenate({code, testkit.COROUTINE_LIBRARY}, context.temp_allocator)
}

@(test)
mistakes_with_coroutines_are_shown_while_typing :: proc(t: ^testing.T) {
	client := start_server(t, with_library(`
=== main.odin
package main

import "co"

Game :: struct {
	is_locked: bool,
}

intro :: proc(game: ^Game) {
	game.is_locked = true
	defer game.is_locked = false
	co.wait(1)
}

main :: proc() {
	game: Game
	co.start(intro, &game)
}
`))
	defer stop_server(client)
	expect_diagnostics(client, `
=== main.odin
package main

import "co"

Game :: struct {
	is_locked: bool,
}

intro :: proc(game: ^Game) {
	game.is_locked = true
	<warning: skipped if the coroutine is stopped|defer game.is_locked = false|>
	co.wait(1)
}

main :: proc() {
	game: Game
	co.start(intro, &game)
}
`)
	type_in_editor(client, `
=== main.odin
 package main
 
 import "co"
 
 Game :: struct {
 	is_locked: bool,
 }
 
 intro :: proc(game: ^Game) {
 	game.is_locked = true
 	defer game.is_locked = false
-	co.wait(1)
 }
 
 main :: proc() {
 	game: Game
 	co.start(intro, &game)
 }
`)
	expect_no_diagnostics(client, `
=== main.odin
package main

import "co"

Game :: struct {
	is_locked: bool,
}

intro :: proc(game: ^Game) {
	game.is_locked = true
	defer game.is_locked = false
}

main :: proc() {
	game: Game
	co.start(intro, &game)
}
`)
}

@(test)
warnings_about_coroutines_can_be_switched_off :: proc(t: ^testing.T) {
	client := start_server(t, with_library(`
=== main.odin
package main

import "co"

log :: proc() {}

intro :: proc() {
	defer log()
	co.wait(1)
}

main :: proc() {
	co.start(intro)
}
=== ravenls.json
{"warn_about_coroutines": false}
`))
	defer stop_server(client)
	expect_no_diagnostics(client, `
=== main.odin
package main

import "co"

log :: proc() {}

intro :: proc() {
	defer log()
	co.wait(1)
}

main :: proc() {
	co.start(intro)
}
`)
}

@(test)
warnings_about_coroutines_follow_edits_in_other_files :: proc(t: ^testing.T) {
	client := start_server(t, with_library(`
=== main.odin
package main

import "co"

log :: proc() {}

intro :: proc() {
	defer log()
	approach()
}

main :: proc() {
	co.start(intro)
}
=== approach.odin
package main

approach :: proc() {
}
`))
	defer stop_server(client)
	testkit.open_document(client, "approach.odin", "package main\n\napproach :: proc() {\n}\n")
	testkit.change_document(client, "approach.odin", "package main\n\nimport \"co\"\n\napproach :: proc() {\n\tco.wait(1)\n}\n")
	expect_diagnostics(client, `
=== main.odin
package main

import "co"

log :: proc() {}

intro :: proc() {
	<warning: skipped if the coroutine is stopped|defer log()|>
	approach()
}

main :: proc() {
	co.start(intro)
}
`)
}
