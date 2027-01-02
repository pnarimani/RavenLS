package e2e_tests

import "../testkit"
import "core:testing"

@(test)
implementations_list_where_a_struct_is_created :: proc(t: ^testing.T) {
	source := `
package game

main :: proc() {
	Player :: struct { lives: int }
	<impl|first|>: Pla<|>yer
	second := <impl|Player|>{lives = 1}
}
`
	client := start_server(t, source)
	defer stop_server(client)
	testkit.expect_implementations(client, source)
}
