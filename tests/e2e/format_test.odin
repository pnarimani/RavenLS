package e2e_tests

import "../testkit"
import "core:testing"

@(test)
the_binary_formats_files_selections_and_typed_lines :: proc(t: ^testing.T) {
	client := testkit.start_server(t, `
=== game.odin
package game
=== ravenls.json5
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
the_binary_keeps_broken_declarations_and_formats_the_others :: proc(t: ^testing.T) {
	client := testkit.start_server(t, "package game\n")
	defer testkit.stop_server(client)
	expect_formatting(client, `
=== broken.odin
 package game

-a  := 1
+a := 1

 broken :: proc() {
   a( (
 }
`)
}
