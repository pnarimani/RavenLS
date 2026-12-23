package e2e_tests

import "core:testing"

@(test)
diagnostics_follow_unsaved_edits :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

score: int = 1
`)
	defer stop_server(client)

	type_in_editor(client, `
 package game

-score: int = 1
+score: int = "one"
`)

	expect_diagnostics(client, `
package game

score: int = <error: Cannot convert|"one"|>
`)
}
