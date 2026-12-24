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
