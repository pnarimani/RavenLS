package unit_tests

import "../../src/format"
import "../../src/lsp"
import "../../src/text"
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
formatting_indents_the_next_line_of_an_unfinished_expression :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 ready :: proc() {
 	total := health +
-	armor
+		armor
 	if total > 0 &&
-	alive {
+		alive {
 		spawn(health,
-		armor)
+			armor)
 	}
 	numbers := []int{1, 2,
-	3, 4}
+		3, 4}
 }
`)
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

@(test)
formatting_keeps_carriage_returns :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "#+build darwin\r\npackage game\r\n\r\nmain :: proc()\r\n{\r\n  a(1 ) // one\r\n\r\n}"
	formatted := format.apply(code, format.edits_of(code))
	testing.expect_value(t, formatted, "#+build darwin\r\npackage game\r\n\r\nmain :: proc() {\r\n\ta(1) // one\r\n}\r\n")
}

@(test)
formatting_a_file_that_is_not_open_sees_its_procedure_bodies :: proc(t: ^testing.T) {
	code := "package game\n\nbroken :: proc() {\n\tx  :=  1  2\n}\n\nmain :: proc()  {\n\tif ready\n\t{\n\t\ta( );\n\t}\n}\n"
	client := testkit.start_in_process_server(t, {{"main.odin", {text = code}}}, testkit.default_options(), is_open = false)
	defer testkit.disconnect(client)
	params := lsp.Document_Formatting_Params{text_document = {testkit.uri_in(client, "main.odin")}}
	edits, answered := testkit.request_result(client, "textDocument/formatting", params, []lsp.Text_Edit)
	testing.expect(t, answered)
	formatted, applied := text.apply_edits(code, edits, client.encoding, context.temp_allocator)
	testing.expect(t, applied)
	testing.expect_value(t, formatted, "package game\n\nbroken :: proc() {\n\tx  :=  1  2\n}\n\nmain :: proc() {\n\tif ready {\n\t\ta()\n\t}\n}\n")
}
