package e2e_tests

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
