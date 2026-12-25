package e2e_tests

import "../testkit"
import "core:strings"
import "core:testing"

@(test)
hover_ignores_files_tagged_for_another_project :: proc(t: ^testing.T) {
	source := `
=== game/aaa.odin
#+build-project-name other
package game

chosen :: proc() -> string { return "" }
=== game/mine.odin
#+build-project-name game
package game

chosen :: proc() -> int { return 1 }
=== game/main.odin
package game

main :: proc() {
	chos<|>en()
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_hover(client, source, "chosen :: proc() -> int")
}

@(test)
hover_describes_a_procedure_of_the_core_library :: proc(t: ^testing.T) {
	source := `
package game

import "core:strings"

main :: proc() { strings.to_up<|>per("a") }
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_hover(client, source, "to_upper :: proc(s: string")
	expect_hover(client, source, "From package `core:strings`")
	expect_hover(client, source, "**Inputs**")
}

@(test)
hover_explains_alignment_and_field_tags :: proc(t: ^testing.T) {
	tag := "\npackage game\n\nEntity :: struct {\n\tname: string `"+`js<|>on:"name"`+"`\n}\n"
	client := start_server(t, tag)
	expect_hover(client, tag, "```odin\njson:\"name\"\n```\n\nThe key in JSON")
	stop_server(client)
	alignment := "\npackage game\n\n@(al<|>ign=8)\nspeed: int\n"
	client = start_server(t, alignment)
	expect_hover(client, alignment, "Sets the alignment of the variable in bytes.")
	stop_server(client)
}

@(test)
hover_reaches_library_code_built_for_a_root_package_without_main :: proc(t: ^testing.T) {
	source := `
=== specs/specs.odin
package specs

import "../lib"

check_the_specs :: proc() {
	_ = lib.wh<|>o
}
=== lib/a.odin
#+build-project-name specs
package lib

who :: 1
=== game/main.odin
package game

import "../lib"

main :: proc() {}
`
	config := strings.concatenate({"=== odinls.json\n", testkit.odin_root_config(testkit.fixture_root(context.temp_allocator)), "\n"}, context.temp_allocator)
	client := start_server(t, strings.concatenate({source, config}, context.temp_allocator))
	defer stop_server(client)
	expect_symbol_search(client, "check_the_specs", {"function specs.check_the_specs"})
	expect_hover(client, source, "who :: 1")
}

@(test)
hover_shows_each_program_its_own_variant_of_a_library :: proc(t: ^testing.T) {
	library :: `=== lib/aaa.odin
#+build-project-name tool
package lib

chosen :: proc() -> string { return "" }
=== lib/mine.odin
#+build-project-name game
package lib

chosen :: proc() -> int { return 1 }
`
	game :: `
=== game/main.odin
package game

import "../lib"

main_of_the_game :: proc() {
	_ = lib.chos<|>en()
}

main :: proc() {}
` + library
	tool :: `
=== tool/main.odin
package tool

import "../lib"

main_of_the_tool :: proc() {
	_ = lib.chos<|>en()
}

main :: proc() {}
` + library
	start :: `
=== game/main.odin
package game

import "../lib"

main_of_the_game :: proc() {
	_ = lib.chosen()
}

main :: proc() {}
=== tool/main.odin
package tool

import "../lib"

main_of_the_tool :: proc() {
	_ = lib.chosen()
}

main :: proc() {}
` + library
	config := strings.concatenate({"=== odinls.json\n", testkit.odin_root_config(testkit.fixture_root(context.temp_allocator)), "\n"}, context.temp_allocator)
	client := start_server(t, strings.concatenate({start, config}, context.temp_allocator))
	defer stop_server(client)
	expect_symbol_search(client, "main_of_the", {"function game.main_of_the_game", "function tool.main_of_the_tool"})
	expect_hover(client, game, "chosen :: proc() -> int")
	expect_hover(client, tool, "chosen :: proc() -> string")
	expect_hover(client, game, "chosen :: proc() -> int")
}
