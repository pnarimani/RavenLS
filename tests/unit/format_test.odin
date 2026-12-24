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

@(test)
a_file_that_is_not_open_is_compared_with_its_whole_bodies :: proc(t: ^testing.T) {
	code := "package game\n\nmain :: proc()\n{\n\tif ready\n\t{\n\t\ta();\n\t}\n}\n"
	client := testkit.start_in_process_server(t, {{"main.odin", {text = code}}}, testkit.default_options(), is_open = false)
	defer testkit.disconnect(client)
	params := lsp.Document_Formatting_Params{text_document = {testkit.uri_in(client, "main.odin")}}
	edits, answered := testkit.request_result(client, "textDocument/formatting", params, []lsp.Text_Edit)
	testing.expect(t, answered)
	formatted, applied := text.apply_edits(code, edits, client.encoding, context.temp_allocator)
	testing.expect(t, applied)
	testing.expect_value(t, formatted, "package game\n\nmain :: proc() {\n\tif ready {\n\t\ta()\n\t}\n}\n")
}

@(test)
formatting_survives_a_file_that_starts_with_an_operator :: proc(t: ^testing.T) {
	for code in ([]string{"/\n", "/", "*\n", "|\n", "<<\n", "%;", "\ufeff/\n", "// a comment\n/\n", ".\n", "->\n"}) {
		expect_formatting_of_any_text(t, code)
	}
}

@(private = "file")
expect_formatting_of_any_text :: proc(t: ^testing.T, code: string) {
	context.allocator = context.temp_allocator
	edits := format.edits_of(code)
	formatted := format.apply(code, edits)
	testing.expectf(t, format.means_the_same(code, formatted), "%q became %q", code, formatted)
	format.edits_after_typing(code, '\n', len(code))
	format.edits_in(code, {0, len(code)})
}

@(test)
typing_the_start_of_a_comment_at_the_top_of_a_file_is_harmless :: proc(t: ^testing.T) {
	expect_formatting_after_typing(t, "\n", `
 /
-<|>
+	
`)
}

@(test)
formatting_a_selection_or_a_typed_line_sees_the_bodies_of_a_file_that_is_not_open :: proc(t: ^testing.T) {
	code := "package game\n\nbroken :: proc() {\n\tx  :=  1  2\n}\n\nmain :: proc()  {\n\ta( );\n}\n"
	client := testkit.start_in_process_server(t, {{"main.odin", {text = code}}}, testkit.default_options(), is_open = false)
	defer testkit.disconnect(client)
	uri := testkit.uri_in(client, "main.odin")
	options := lsp.Formatting_Options{tab_size = 4}
	selection := lsp.Document_Range_Formatting_Params{text_document = {uri}, range = {{6, 0}, {8, 1}}, options = options}
	typed := lsp.Document_On_Type_Formatting_Params{text_document = {uri}, position = {7, 6}, character = ";", options = options}
	edits, answered := testkit.request_result(client, "textDocument/rangeFormatting", selection, []lsp.Text_Edit)
	testing.expect(t, answered)
	formatted, applied := text.apply_edits(code, edits, client.encoding, context.temp_allocator)
	testing.expect(t, applied)
	testing.expect_value(t, formatted, "package game\n\nbroken :: proc() {\n\tx  :=  1  2\n}\n\nmain :: proc() {\n\ta()\n}\n")

	edits, answered = testkit.request_result(client, "textDocument/onTypeFormatting", typed, []lsp.Text_Edit)
	testing.expect(t, answered)
	formatted, applied = text.apply_edits(code, edits, client.encoding, context.temp_allocator)
	testing.expect(t, applied)
	testing.expect_value(t, formatted, "package game\n\nbroken :: proc() {\n\tx  :=  1  2\n}\n\nmain :: proc()  {\n\ta();\n}\n")
}
