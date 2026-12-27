package e2e_tests

import "core:testing"

@(test)
definition_reaches_the_libraries_of_the_compiler :: proc(t: ^testing.T) {
	source := `
package game

import "core:strings"

main :: proc() { strings.to_up<|>per("a") }
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_definition_in_library(client, source, "strings/conversion.odin", "to_upper")
}
