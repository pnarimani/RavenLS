package e2e_tests

import "../testkit"
import "core:testing"

@(test)
the_binary_formats_files_selections_and_typed_lines :: proc(t: ^testing.T) {
	client := testkit.start_server(t, `
=== game.odin
package game
=== ravenls.json
{"format": {"max_blank_lines": 1}}
`)
	defer testkit.stop_server(client)
	expect_formatting(client, `
=== whole.odin
 package game

-
-main :: proc()
-{
-  a( "ü" ) ;
+main :: proc() {
+	a("ü")
 }
`)
	expect_formatting(client, `
=== selection.odin
 package game

 a  := 1
-<sel|bc  := 2|>
+bc := 2
`)
	expect_formatting_after_typing(client, ";", `
=== typed.odin
 package game

 main :: proc() {
 a( )
-b( ) ;<|>
+	b();
 }
`)
}

@(test)
the_binary_formats_nothing_in_broken_declarations :: proc(t: ^testing.T) {
	client := testkit.start_server(t, "package game\n")
	defer testkit.stop_server(client)
	expect_no_formatting(client, `
=== broken.odin
package game

main :: proc() {
  a( (
}
`)
}

@(test)
the_binary_separates_control_flow_if_the_project_asks_for_it :: proc(t: ^testing.T) {
	client := testkit.start_server(t, `
=== game.odin
package game
=== ravenls.json
{"format": {"blank_lines_after_control_flow": 1}}
`)
	defer testkit.stop_server(client)
	expect_formatting(client, `
=== separated.odin
 package game

 main :: proc() {
 	defer a()
 	defer b()
+
 	c()
 }
`)
}
