package integration_tests

import "../../src/lsp"
import "../testkit"
import "core:slice"
import "core:testing"

@(test)
real_collections_offer_their_packages_and_files :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "package game\n", odin_root = ODIN_ROOT)
	defer testkit.disconnect(client)
	expect_completions(client, "=== a.odin\npackage a\n\nimport \"core:<|>\"\n", includes = {"strings", "encoding/json", "sys/posix"}, excludes = {"raylib", "core:strings"})
	expect_completions(client, "=== b.odin\npackage a\n\nimport \"vendor:ray<|>\"\n", includes = {"raylib"}, excludes = {"box3d"})
	expect_completions(client, "=== c.odin\npackage a\n\nimport \"ray<|>\"\n", includes = {"vendor:raylib"})
}

@(test)
the_most_likely_packages_come_first :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start_indexed_server(t, "package game\n", odin_root = ODIN_ROOT)
	defer testkit.disconnect(client)
	testkit.open_document(client, "a.odin", "")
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
		testkit.change_document(client, "a.odin", code)
		params := lsp.Completion_Params {
			text_document = {testkit.uri_in(client, "a.odin")},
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
		testing.expectf(t, 0 < place && place <= c.place, "%q offers %q as number %d instead of %d", c.typed, c.wanted, place, c.place)
	}
}
