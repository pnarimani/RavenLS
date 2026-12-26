package e2e_tests

import "core:testing"

@(test)
the_binary_answers_as_soon_as_a_file_is_opened :: proc(t: ^testing.T) {
	source := `
package game

import "core:strings"

main :: proc() {
	pa<|>rts := strings.split("a b", " ")
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_hover(client, source, "parts: []string")
}

@(test)
the_binary_answers_in_a_half_typed_file_as_soon_as_it_is_opened :: proc(t: ^testing.T) {
	source := `
package game

import "core:strings"

main :: proc() {
	pa<|>rts := strings.split("a b", " ")
	parts.
}

next ::
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_hover(client, source, "parts: []string")
}
