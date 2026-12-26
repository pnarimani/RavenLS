package e2e_tests

import "core:testing"

@(test)
the_binary_completes_an_unroll_in_half_typed_code :: proc(t: ^testing.T) {
	source := "\npackage game\n\nLANES :: 4\n\nmain :: proc(values: []int, names: map[string]int) {\n\t#unroll(2) for value in <|>\n"
	client := start_server(t, source)
	defer stop_server(client)
	expect_completions(client, source, {"values"}, {"names"})
}

@(test)
the_binary_reports_a_mistake_with_an_unroll :: proc(t: ^testing.T) {
	source := `
package game

main :: proc(values: []int) {
	#unroll for value in <error: Cannot iterate over|values|> {
		_ = value
	}
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_diagnostics(client, source)
}
