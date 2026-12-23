package e2e_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"

@(test)
the_binary_links_imports_of_unsaved_code :: proc(t: ^testing.T) {
	client := start_server(t, "package game\n")
	defer stop_server(client)
	type_in_editor(client, `
 package game
+
+import "core:strings"
`)
	params := lsp.Text_Document_Params{{testkit.uri_in(client, "main.odin")}}
	links, _ := testkit.request_result(client, "textDocument/documentLink", params, []lsp.Document_Link)
	if testing.expect_value(t, len(links), 1) {
		testing.expect(t, strings.has_suffix(links[0].target, "/core/strings/strings.odin"), links[0].target)
		testing.expect_value(t, links[0].range, lsp.Range{{2, 8}, {2, 20}})
	}
}
