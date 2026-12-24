package e2e_tests

import "core:testing"

@(test)
highlights_mark_every_use_in_the_file :: proc(t: ^testing.T) {
	source := `
package game

main :: proc() {
	<write|score|> := 1
	<write|score|> += 2
	print(<read|sc<|>ore|>)
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_highlights(client, source)
}
