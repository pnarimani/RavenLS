package integration_tests

import "../../src/lsp"
import "../testkit"
import "core:slice"
import "core:testing"

@(test)
real_collections_can_be_searched_and_imported :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "package game\n", odin_root = ODIN_ROOT)
	defer testkit.disconnect(client)
	expect_real_symbols(client)
	expect_real_paths(client)
	expect_likely_packages_first(client)
	expect_real_import(client)
}

@(private = "file")
expect_real_symbols :: proc(client: ^testkit.Client) {
	expect_symbol_search(client, "strings.split_multi_iterate", {"function strings.split_multi_iterate"})
	expect_symbol_search(client, "raylib.InitWindow", {"function raylib.InitWindow"})
	expect_symbol_search(client, "json.unmarshal_string", {"function json.unmarshal_string", "function json.unmarshal_string_token", "function json.unmarshal_string_token_alloc"})
	symbols, _ := testkit.request_result(client, "workspace/symbol", lsp.Workspace_Symbol_Params{"read_entire_file"}, []lsp.Workspace_Symbol)
	if testing.expect(client.t, len(symbols) > 1) {
		testing.expect_value(client.t, symbols[0].name, "read_entire_file")
	}
}

@(private = "file")
expect_real_paths :: proc(client: ^testkit.Client) {
	expect_completions(client, "=== a.odin\npackage a\n\nimport \"core:<|>\"\n", includes = {"strings", "encoding/json", "sys/posix"}, excludes = {"raylib", "core:strings"})
	expect_completions(client, "=== b.odin\npackage a\n\nimport \"vendor:ray<|>\"\n", includes = {"raylib"}, excludes = {"box3d"})
	expect_completions(client, "=== c.odin\npackage a\n\nimport \"ray<|>\"\n", includes = {"vendor:raylib"})
}

@(private = "file")
expect_likely_packages_first :: proc(client: ^testkit.Client) {
	context.allocator = context.temp_allocator
	testkit.open_document(client, "ranked.odin", "")
	cases := []struct {typed, wanted: string, place: int}{
		{"core:f", "fmt", 1},
		{"core:t", "time", 2},
		{"core:o", "os", 1},
		{"core:l", "log", 1},
		{"core:s", "strings", 6},
		{"core:js", "encoding/json", 2},
		{"s", "core:strings", 8},
		{"fm", "core:fmt", 1},
		{"core:", "bufio", 12},
	}
	for c in cases {
		code := testkit.join_source("package game\n\nimport \"", c.typed, "\"\n")
		testkit.change_document(client, "ranked.odin", code)
		params := lsp.Completion_Params {
			text_document = {testkit.uri_in(client, "ranked.odin")},
			position      = {2, u32(len("import \"") + len(c.typed))},
		}
		list, _ := testkit.request_result(client, "textDocument/completion", params, lsp.Completion_List)
		slice.sort_by(list.items, proc(a, b: lsp.Completion_Item) -> bool {
			return a.sort_text < b.sort_text
		})
		place := 0
		for item, i in list.items {
			if item.label == c.wanted {
				place = i + 1
			}
		}
		testing.expectf(client.t, 0 < place && place <= c.place, "%q offers %q as number %d instead of %d", c.typed, c.wanted, place, c.place)
	}
}

@(private = "file")
expect_real_import :: proc(client: ^testkit.Client) {
	expect_quick_fix(client, "Import \"core:encoding/json\"", `
=== other.odin
 package game
 
+import "core:encoding/json"
 import "core:fmt"
 
 main :: proc() { json.un<|>marshal(nil, nil) }
`)
}
