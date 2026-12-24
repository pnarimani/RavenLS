package e2e_tests

import "core:testing"

@(test)
the_binary_grows_a_selection_in_changed_code :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

main :: proc() {}
`)
	defer stop_server(client)
	type_in_editor(client, `
 package game
 
-main :: proc() {}
+main :: proc() { heal(player) }
`)
	expect_selections(client, `
package game

main :: proc() { heal(pla<|>yer) }
`, {"player", "heal(player)", "{ heal(player) }", "proc() { heal(player) }", "main :: proc() { heal(player) }"})
}
