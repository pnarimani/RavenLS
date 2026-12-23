package integration_tests

import "../../src/lsp"
import "../testkit"
import "core:testing"

@(test)
symbols_of_real_libraries_are_found_with_their_package :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "package game\n\nmain :: proc() {}\n", odin_root = ODIN_ROOT)
	defer testkit.disconnect(client)
	expect_symbol_search(client, "strings.split_multi_iterate", {"function strings.split_multi_iterate"})
	expect_symbol_search(client, "raylib.InitWindow", {"function raylib.InitWindow"})
	expect_symbol_search(client, "json.unmarshal_string", {"function json.unmarshal_string", "function json.unmarshal_string_token", "function json.unmarshal_string_token_alloc"})
	symbols, _ := testkit.request_result(client, "workspace/symbol", lsp.Workspace_Symbol_Params{"read_entire_file"}, []lsp.Workspace_Symbol)
	if testing.expect(t, len(symbols) > 1) {
		testing.expect_value(t, symbols[0].name, "read_entire_file")
	}
}
