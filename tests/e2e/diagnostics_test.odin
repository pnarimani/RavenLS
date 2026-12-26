package e2e_tests

import "../testkit"
import "core:fmt"
import "core:slice"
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
missing_compiler_path :: proc() -> []string {
	when ODIN_OS == .Windows {
		return slice.clone([]string{`PATH=C:\nowhere`}, context.temp_allocator)
	} else {
		return slice.clone([]string{"PATH=/nowhere"}, context.temp_allocator)
	}
}

@(private = "file")
missing_temporary_directory :: proc() -> []string {
	when ODIN_OS == .Windows {
		return slice.clone([]string{`TEMP=C:\nowhere`, `TMP=C:\nowhere`}, context.temp_allocator)
	} else {
		return slice.clone([]string{"TMPDIR=/nowhere"}, context.temp_allocator)
	}
}

@(test)
a_missing_compiler_is_mentioned_once :: proc(t: ^testing.T) {
	client := testkit.start_with_environment(t, missing_compiler_path(), `
=== main.odin
package game
=== ravenls.json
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
	client := testkit.start_with_environment(t, missing_temporary_directory(), `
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

@(test)
errors_follow_imports_of_library_files_tagged_for_the_program :: proc(t: ^testing.T) {
	client := start_server(t, `
=== util/util.odin
package util

ID :: 1
=== lib/a.odin
#+build-project-name game
package lib

import "../util"

WHO :: util.ID
=== game/main.odin
package game

import "../lib"

main :: proc() {
	x: int = lib.WHO
	_ = x
}
`)
	defer stop_server(client)
	expect_no_diagnostics(client, `
=== util/util.odin
package util

ID :: 1
`)
	type_in_editor(client, `
=== util/util.odin
 package util

-ID :: 1
+ID :: "one"
`)
	testkit.save_document(client, "util/util.odin")
	expect_diagnostics(client, `
=== game/main.odin
package game

import "../lib"

main :: proc() {
	x: int = <error: Cannot convert|lib.WHO|>
	_ = x
}
`)
}

@(test)
an_error_in_generic_code_stays_until_the_call_is_gone :: proc(t: ^testing.T) {
	client := start_server(t, `
=== app/main.odin
package app

import "../shared"

main :: proc() { shared.use(1) }
=== shared/shared.odin
package shared

use :: proc(value: $T) {}
=== other/other.odin
package other

import "../shared"
`)
	defer stop_server(client)
	expect_no_diagnostics(client, `
=== shared/shared.odin
package shared

use :: proc(value: $T) {}
`)
	type_in_editor(client, `
=== shared/shared.odin
 package shared

-use :: proc(value: $T) {}
+use :: proc(value: $T) { missing = 1 }
`)
	expect_diagnostics(client, `
=== shared/shared.odin
package shared

use :: proc(value: $T) { <error: Undeclared name: missing|missing|> = 1 }
`)

	type_in_editor(client, `
=== other/other.odin
 package other

 import "../shared"
+
+score: int = "one"
`)
	expect_diagnostics(client, `
=== other/other.odin
package other

import "../shared"

score: int = <error: Cannot convert|"one"|>
=== shared/shared.odin
package shared

use :: proc(value: $T) { <error: Undeclared name: missing|missing|> = 1 }
`)

	type_in_editor(client, `
=== app/main.odin
 package app

 import "../shared"

-main :: proc() { shared.use(1) }
+main :: proc() {}
`)
	expect_no_diagnostics(client, `
=== shared/shared.odin
package shared

use :: proc(value: $T) { missing = 1 }
`)
}

@(test)
a_syntax_error_saved_into_a_closed_program_is_shown :: proc(t: ^testing.T) {
	client := start_server(t, `
=== game/game.odin
package game

SPEED :: 1
=== tools/one.odin
package main

import "../game"

main :: proc() { _ = game.SPEED }
=== tools/two.odin
package main

import "../game"

main :: proc() { _ = game.SPEED }
`)
	defer stop_server(client)

	testkit.change_on_disk(client, "tools/two.odin", "package main\n\nimport \"../game\"\n\nmain :: proc() {\n\tx := )\n}\n")

	expect_diagnostics(client, `
=== game/game.odin
package game

SPEED :: 1
=== tools/one.odin
package main

import "../game"

main :: proc() { _ = game.SPEED }
=== tools/two.odin
package main

import "../game"

main :: proc() {
	x := <error: Expected an operand|)|>
}
`)
}
