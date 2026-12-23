package e2e_tests

import "core:testing"

@(test)
the_binary_updates_the_outline_while_typing :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

heal :: proc() {}
`)
	defer stop_server(client)
	type_in_editor(client, `
 package game
 
 heal :: proc() {}
+
+Player :: struct {
+	health: int,
+}
`)
	expect_symbols(client, `
package game

heal :: proc() {}

<symbol|<name|Player|> :: struct {
	health: int,
}|>
`, `
function heal: proc()
struct Player: struct
	field health: int
`)
}
