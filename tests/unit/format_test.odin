package unit_tests

import "../testkit"
import "core:testing"

@(test)
formatting_removes_spaces_at_the_end_of_lines :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-score := 1   
-	
+score := 1
+
 lives := 3
`)
}

@(test)
formatting_ends_the_file_with_one_line_break :: proc(t: ^testing.T) {
	expect_formatting(t, " package game\n \n score := 1\n-\n-\n")
}

@(test)
formatting_adds_the_missing_last_line_break :: proc(t: ^testing.T) {
	client := testkit.start_in_process_server(t, {{"main.odin", {text = "package game\n\nscore := 1"}}}, testkit.default_options())
	defer testkit.disconnect(client)
	testing.expect_value(t, testkit.formatted(client, "main.odin"), "package game\n\nscore := 1\n")
}

@(test)
formatting_leaves_an_empty_file_alone :: proc(t: ^testing.T) {
	expect_no_formatting(t, "")
}
