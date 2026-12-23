package integration_tests

import "../testkit"
import "core:strings"
import "core:testing"

@(test)
hover_shows_the_documentation_of_the_core_library :: proc(t: ^testing.T) {
	source := `
package game

import "core:strings"

main :: proc() { strings.to_low<|>er("A") }
`
	expect_hover(t, source, "to_lower :: proc(s: string, allocator := context.allocator) -> (res: string, err: runtime.Allocator_Error) #optional_allocator_error\n```\n\nFrom package `core:strings`")
	expect_hover(t, source, "*Allocates Using Provided Allocator*")
	expect_hover(t, source, "**Inputs**\n- s: ")
	expect_hover(t, source, "**Example**\n```odin\nimport \"core:fmt\"")
	expect_hover(t, source, "**Output**\n```text\n")
}

@(test)
hover_shows_types_and_packages_of_libraries :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

import "core:strings"

builder: strings.Buil<|>der
`, "Size 40 bytes, alignment 8\n\nOffsets: `buf` 0")
	expect_hover(t, `
package game

import "core:<|>mem"
`, "Various allocators and provides helpers")
	expect_hover(t, `
package game

import rl "vendor:raylib"

main :: proc() { rl.Init<|>Window(1, 2, "a") }
`, "InitWindow :: proc(width, height: c.int, title: cstring)")
	expect_hover(t, `
package game

import rl "vendor:raylib"

main :: proc() { rl.Init<|>Window(1, 2, "a") }
`, "Foreign, from the library `lib`, with the calling convention `c`")
	expect_hover(t, `
package game

import rl "vendor:raylib"

color := rl.R<|>ED
`, "RED :: Color{ 230, 41, 55, 255 }")
}

@(test)
hover_shows_the_overload_of_a_builtin_group :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

main :: proc() {
	list: [dynamic]int
	app<|>end(&list, 1)
}
`, "of `append`")
	expect_hover(t, `
package game

main :: proc() {
	list := ma<|>ke([]int, 3)
}
`, "Here: `proc")
}

@(private = "file")
UNFINISHED :: []string {
	"\tplayer.health<|>",
	"\tplayer.health<|>.",
	"\tplayer.health<|> +",
	"\tif player.health<|>",
	"\tfor player.health<|> <",
	"\theal(player.health<|>",
	"\theal(player.health<|>,",
	"\tplayers := []Player{{health = player.health<|>",
	"\treturn player.health<|> if",
	"\tswitch player.health<|> { case",
	"\tplayer.health<|> = ",
	"\tvalue := (player.health<|>",
	"\tvalue := list[player.health<|>",
	"\tdefer { player.health<|>",
}

@(test)
hover_works_in_unfinished_code :: proc(t: ^testing.T) {
	for line in UNFINISHED {
		for ending in ([]string{"", "\n}\n", "\n\theal(1)\n}\n\nstop :: proc() {}\n"}) {
			source := strings.concatenate({"package game\n\nPlayer :: struct { name: string, health: int }\n\nheal :: proc(amount: int) {}\n\nmain :: proc(player: ^Player, list: []int) {\n", line, ending}, context.temp_allocator)
			expect_hover(t, source, "```odin\nhealth: int\n```\n\nField of `Player` at offset 16")
		}
	}
}

@(test)
hover_follows_edits_of_a_declaration :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	before := "package game\n\nheal :: proc(amount: int) {}\n\nmain :: proc() { he<|>al() }\n"
	files, _ := testkit.parse_project(before)
	client := testkit.start_in_process_server(t, files, testkit.default_options())
	defer testkit.disconnect(client)
	expect_hover(client, before, "heal :: proc(amount: int)")
	testkit.type_in_editor(client, `
 package game
 
-heal :: proc(amount: int) {}
+// Gives health back.
+heal :: proc(amount: f32) {}
 
 main :: proc() { heal() }
`)
	expect_hover(client, `
package game

// Gives health back.
heal :: proc(amount: f32) {}

main :: proc() { he<|>al() }
`, "heal :: proc(amount: f32)\n```\n\n---\n\nGives health back.")
}
