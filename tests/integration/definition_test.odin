package integration_tests

import "../testkit"
import "core:testing"

@(test)
definition_reaches_the_libraries_of_the_compiler :: proc(t: ^testing.T) {
	expect_definition_in_library(t, `
package game

import "core:strings"

main :: proc() { strings.to_up<|>per("a") }
`, "strings/conversion.odin", "to_upper")
	expect_definition_in_library(t, `
package game

import rl "vendor:raylib"

main :: proc() { rl.Init<|>Window(1, 2, "a") }
`, "raylib/raylib.odin", "InitWindow")
	expect_definition_in_library(t, `
package game

main :: proc() {
	list: [dynamic]int
	app<|>end(&list, 1)
}
`, "runtime/core_builtin.odin", "append_elem")
	expect_definition_in_library(t, `
package game

size := le<|>n("abc")
`, "builtin/builtin.odin", "len")
}

@(private = "file")
BEFORE_THE_EDIT :: `
=== main.odin
package game

main :: proc() { he<|>al() }
=== player.odin
package game

<def|heal|> :: proc() {}
`

@(private = "file")
AFTER_THE_EDIT :: `
=== main.odin
package game

main :: proc() { he<|>al() }
=== player.odin
package game

lives := 3

<def|heal|> :: proc() {}
`

@(test)
definition_follows_edits_in_another_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(BEFORE_THE_EDIT)
	client := testkit.start_in_process_server(t, files, testkit.default_options())
	defer testkit.disconnect(client)
	expect_definition(client, BEFORE_THE_EDIT)
	testkit.type_in_editor(client, `
=== player.odin
 package game
 
+lives := 3
+
 heal :: proc() {}
`)
	expect_definition(client, AFTER_THE_EDIT)
}

@(test)
definition_leads_to_the_variant_of_the_program_that_asks :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := `
=== game/main.odin
package game

import "../lib"

main :: proc() {
	_ = lib.chos<|>en(
=== tool/main.odin
package tool

import "../lib"

main :: proc() {}
=== lib/aaa.odin
#+build-project-name tool
package lib

chosen :: proc() -> string { return "" }
=== lib/mine.odin
#+build-project-name game
package lib

<def|chosen|> :: proc() -> int { return 1 }
`
	files, _ := testkit.parse_project(source, testkit.KNOWN_LABELS)
	client := testkit.start_indexed_project(t, files)
	defer testkit.disconnect(client)
	expect_definition(client, source)
}
