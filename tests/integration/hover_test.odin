package integration_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"
import "core:time"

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

@(test)
hover_ignores_files_tagged_for_another_project :: proc(t: ^testing.T) {
	expect_hover(t, `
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
`, "chosen :: proc() -> int")
}

@(test)
hover_explains_procedures_of_the_language :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	expected := [][3]string {
		{"len", "len :: proc(array: Array_Type) -> int", "The number of elements"},
		{"offset_of", "offset_of :: proc{offset_of_selector, offset_of_member}", "How many bytes lie before a field"},
		{"quaternion", "quaternion :: proc(imag, jmag, kmag, real: Float) -> Quaternion_Type", "Makes a quaternion from its four named parts"},
		{"expand_values", "expand_values :: proc(value: Struct_Or_Array) -> (A, B, C, ...)\n", "into several values"},
		{"compress_values", "compress_values :: proc(values: ...) -> Struct_Or_Array_Like_Type\n", "the opposite of `expand_values`"},
		{"min", "min :: proc(values: ..T) -> T\n", "The smallest of the values"},
		{"max", "max :: proc(values: ..T) -> T", "The largest of the values"},
		{"soa_zip", "soa_zip :: proc(slices: ...) -> #soa[]Struct\n", "Joins slices"},
		{"soa_unzip", "soa_unzip :: proc(value: $S/#soa[]$E) -> (slices: ...)\n", "one slice for each field"},
		{"unreachable", "unreachable :: proc() -> !\n", "never gets here"},
		{"raw_data", "raw_data :: proc(t: $T) -> rawptr", "The pointer to the first element"},
	}
	for builtin in expected {
		source := strings.concatenate({"package game\n\nmain :: proc() { ", builtin[0][:1], "<|>", builtin[0][1:], "() }\n"})
		expect_hover(t, source, builtin[1])
		expect_hover(t, source, builtin[2])
	}
}

@(test)
hover_explains_alignment_and_field_tags :: proc(t: ^testing.T) {
	expect_hover(t, `
package game

@(al<|>ign=8)
speed: int
`, "```odin\n@(align)\n```\n\nSets the alignment of the variable in bytes.")
	expect_hover(t, "\npackage game\n\nEntity :: struct {\n\tname: string `"+`js<|>on:"name"`+"`\n}\n", "```odin\njson:\"name\"\n```\n\nThe key in JSON")
}

@(private = "file")
LIBRARY_FOR_TWO_PROGRAMS :: `
=== lib/use.odin
package lib

total :: proc() { hid<|>den() }
=== lib/aaa.odin
#+build-project-name !game
package lib

hidden :: proc() {}
=== game/main.odin
package game

main :: proc() {}
`

@(test)
a_library_follows_the_program_that_starts_to_import_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(LIBRARY_FOR_TWO_PROGRAMS)
	client := testkit.start_indexed_project(t, files)
	defer testkit.disconnect(client)
	expect_hover(client, LIBRARY_FOR_TWO_PROGRAMS, "hidden :: proc()")
	testkit.type_in_editor(client, `
=== game/main.odin
 package game

+import "../lib"
+
 main :: proc() {}
`)
	code := testkit.code_at(client, "lib/use.odin")
	params := lsp.Text_Document_Position_Params{{testkit.uri_in(client, "lib/use.odin")}, testkit.position_in(client, code, strings.index(code, "den()"))}
	started := time.tick_now()
	for time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		answer, answered := testkit.request_result(client, "textDocument/hover", params, Maybe(lsp.Hover))
		if _, is_shown := answer.?; !answered || !is_shown {
			return
		}
		time.sleep(5 * time.Millisecond)
	}
	testing.expect(t, false, "the file for other programs is still compiled")
}
