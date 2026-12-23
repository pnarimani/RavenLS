package unit_tests

import "../../src/lsp"
import "../../src/text"
import "../testkit"
import "core:testing"

@(test)
the_structure_of_a_file_is_right_in_both_encodings :: proc(t: ^testing.T) {
	for name, encoding in ([text.Encoding]string{.Utf8 = "utf-8", .Utf16 = "utf-16"}) {
		context.allocator = context.temp_allocator
		options := testkit.default_options()
		options.position_encodings = {name}
		options.folds_characters = true
		files, _ := testkit.parse_project("=== start.odin\npackage game\n=== aé𝄞/logo é𝄞.png\n=== aé𝄞/b.txt\n")
		client := testkit.start_in_process_server(t, files, options)
		defer testkit.disconnect(client)
		testing.expect_value(t, client.encoding, encoding)

		expect_folds(client, `
=== folds.odin
package game

/* é𝄞 */ x := []string{<fold|
	"é𝄞",
/* é𝄞 */ |>}
`)
		expect_selections(client, "=== selection.odin\npackage game\n\nx := \"é𝄞\" + na<|>me + \"é𝄞\"\n", {
			"name",
			"\"é𝄞\" + name",
			"\"é𝄞\" + name + \"é𝄞\"",
			"x := \"é𝄞\" + name + \"é𝄞\"",
		})
		expect_links(client, `
=== links.odin
package game

x, y := "é𝄞", #load("<link: aé𝄞/logo é𝄞.png|aé𝄞/logo é𝄞.png|>")
`)
		expect_completion_edit(client, "logo é𝄞.png", `
=== completion.odin
 package game
 
-x, y := "é𝄞", #load("aé𝄞/lo<|>go.jpg", string)
+x, y := "é𝄞", #load("aé𝄞/logo é𝄞.png", string)
`)
		expect_source_action(client, lsp.SOURCE_ORGANIZE_IMPORTS, "Organize imports", `
=== imports.odin
 package game<|>
 
-import "core:strings" // é𝄞
 import "core:fmt"
+import "core:strings" // é𝄞
`)
		expect_document_symbols_of_wide_text(client)
	}
}

@(private = "file")
expect_document_symbols_of_wide_text :: proc(client: ^testkit.Client) {
	code := "package game\n\n/* é𝄞 */ naïve := 1\n"
	testkit.open_document(client, "outline.odin", code)
	params := lsp.Text_Document_Params{{testkit.uri_in(client, "outline.odin")}}
	symbols, _ := testkit.request_result(client, "textDocument/documentSymbol", params, []lsp.Document_Symbol)
	if testing.expect_value(client.t, len(symbols), 1) {
		range := symbols[0].selection_range
		lines := text.line_starts(code)
		written := code[text.offset_at(code, lines, range.start, client.encoding):text.offset_at(code, lines, range.end, client.encoding)]
		testing.expect_value(client.t, written, "naïve")
	}
}
