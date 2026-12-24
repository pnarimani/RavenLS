package e2e_tests

import "core:testing"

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
