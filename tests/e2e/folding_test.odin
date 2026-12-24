package e2e_tests

import "core:testing"

@(test)
the_binary_folds_code_that_is_still_incomplete :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

heal :: proc() {
	wait()
}
`)
	defer stop_server(client)
	type_in_editor(client, `
 package game
 
 heal :: proc() {
+	if is_dead {
 	wait()
 }
`)
	expect_folds(client, `
package game

heal :: proc() {<fold|
	if is_dead {
	wait()|>
}
`)
}
