package e2e_tests

import "../testkit"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
diagnostics_follow_unsaved_edits :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

score: int = 1
`)
	defer stop_server(client)

	type_in_editor(client, `
 package game

-score: int = 1
+score: int = "one"
`)

	expect_diagnostics(client, `
package game

score: int = <error: Cannot convert|"one"|>
`)
}

@(test)
errors_follow_the_user_through_a_whole_session :: proc(t: ^testing.T) {
	client := start_server(t, `
=== app/main.odin
package app

import "../game"

main :: proc() { game.heal(5) }
=== game/player.odin
package game

heal :: proc(amount: int) {}
`)
	defer stop_server(client)
	expect_no_diagnostics(client, `
=== app/main.odin
package app

import "../game"

main :: proc() { game.heal(5) }
`)
	type_in_editor(client, `
=== game/player.odin
 package game

-heal :: proc(amount: int) {}
+heal :: proc(amount: int, ) { return 1 }
`)
	expect_diagnostics(client, `
=== game/player.odin
package game

heal :: proc(amount: int, ) { return <error: |1|> }
`)
	type_in_editor(client, `
=== game/player.odin
 package game

-heal :: proc(amount: int, ) { return 1 }
+heal :: proc(amount: string) {}
`)
	expect_diagnostics(client, `
=== app/main.odin
package app

import "../game"

main :: proc() { game.heal(<error: Cannot convert|5|>) }
=== game/player.odin
package game

heal :: proc(amount: string) {}
`)
	testkit.save_document(client, "game/player.odin")
	testkit.close_document(client, "game/player.odin")
	type_in_editor(client, `
=== app/main.odin
 package app

 import "../game"

-main :: proc() { game.heal(5) }
+main :: proc() { game.heal("five") }
`)
	expect_no_diagnostics(client, `
=== app/main.odin
package app

import "../game"

main :: proc() { game.heal("five") }
`)
}

@(private = "file")
start_with_environment :: proc(t: ^testing.T, environment, source: string) -> ^testkit.Client {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	binary := os.get_env(testkit.ODINLS.variable, context.allocator)
	if binary == "" {
		binary = testkit.ODINLS.default_path
	}
	absolute, _ := os.get_absolute_path(binary, context.allocator)
	testkit.write_file(directory, "odinls", fmt.tprintf("#!/bin/sh\n%s exec '%s'\n", environment, absolute))
	wrapper := testkit.path_in(directory, "odinls")
	_ = os.change_mode(wrapper, os.Permissions_All)
	return start_server(t, source, {"", wrapper})
}

@(test)
a_missing_compiler_is_mentioned_once :: proc(t: ^testing.T) {
	client := start_with_environment(t, "PATH=/nowhere", `
=== main.odin
package game
=== odinls.json
{"odin_root": "odin"}
=== odin/core/core.odin
package core
=== odin/base/base.odin
package base
`)
	defer stop_server(client)
	for i in 0 ..< 3 {
		code := fmt.tprintf("package game\n\nx := %d\n", i)
		testkit.change_document(client, "main.odin", code)
		expect_no_diagnostics(client, code)
	}
	message, arrived := testkit.wait_for_call(client, .Notification, "window/showMessage")
	testing.expect(t, arrived && strings.contains(message.params, "compiler was not found"))
	message, arrived = testkit.wait_for_call(client, .Notification, "window/showMessage", testkit.QUIET_TIME)
	testing.expectf(t, !arrived, "one message too many: %s", message.params)
}

@(test)
without_a_temporary_directory_saved_code_is_checked :: proc(t: ^testing.T) {
	client := start_with_environment(t, "TMPDIR=/nowhere", `
package game

score: int = 1
`)
	defer stop_server(client)
	expect_no_diagnostics(client, `
package game

score: int = 1
`)
	type_in_editor(client, `
 package game

-score: int = 1
+score: int = "one"
`)
	expect_no_diagnostics(client, `
package game

score: int = "one"
`)
	testkit.save_document(client, "main.odin")
	expect_diagnostics(client, `
package game

score: int = <error: Cannot convert|"one"|>
`)
	message, arrived := testkit.wait_for_call(client, .Notification, "window/showMessage")
	testing.expect(t, arrived && strings.contains(message.params, "temporary directory"))
}
