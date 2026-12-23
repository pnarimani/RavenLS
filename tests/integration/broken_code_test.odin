package integration_tests

import "../../src/lsp"
import "../../src/text"
import "../testkit"
import "core:encoding/json"
import "core:math/rand"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file", rodata)
scraps := []string{"{", "}", "(", ")", "[", "\"", "`", "'", "/*", "*/", "//", "import \"", "import", "foreign import x {", "when", "else", "#load(\"", "struct {", "enum", "union {", "case", ":", "::", "@(", "é", "\r\n", "\n", ",", "proc", "using", "\\", ".", "\x00"}

@(test)
every_request_about_the_structure_survives_broken_code :: proc(t: ^testing.T) {
	path, _ := os.join_path({ODIN_ROOT, "core/net/url.odin"}, context.temp_allocator)
	original, _ := os.read_entire_file(path, context.temp_allocator)
	head := "package net\n\nimport \"core:fmt\" // text\nimport \"../shapes\"\nforeign import lib { \"system:a\", \"b.a\" }\n\n@(test)\nCOLOR :: enum u8 { Red = 1, Blue }\nShape :: union { int }\nFlags :: bit_field u8 { a: int | 1 }\nwhen ODIN_DEBUG { LOGO :: #load(\"a.png\") } else { x := [?]int{1, 2} }\n"
	code := strings.concatenate({head, string(original)}, context.temp_allocator)
	client := start_indexed_server(t, "package start\n")
	defer testkit.disconnect(client)
	testkit.open_document(client, "main_2.odin", code)
	uri := testkit.uri_in(client, "main_2.odin")
	document := lsp.Text_Document_Identifier{uri}
	methods := []string{"textDocument/documentSymbol", "textDocument/foldingRange", "textDocument/documentLink"}
	for round in 0 ..< 400 {
		broken := code
		for _ in 0 ..< 1 + round % 3 {
			at := rand.int_max(1 + (len(broken) if round % 2 == 0 else min(len(head), len(broken))))
			end := min(len(broken), at + rand.int_max(12))
			scrap := scraps[rand.int_max(len(scraps))]
			broken = strings.concatenate({broken[:at], scrap, broken[end:] if round % 5 != 0 else ""}, context.temp_allocator)
			broken = strings.to_valid_utf8(broken, "?", context.temp_allocator)
		}
		testkit.change_document(client, "main_2.odin", broken)
		for method in methods {
			_, answered := testkit.request_result(client, method, lsp.Text_Document_Params{document}, json.Value)
			testing.expectf(t, answered, "%s fails for:\n%s", method, broken)
		}
		offset := rand.int_max(1 + (len(broken) if round % 2 == 0 else min(len(head), len(broken))))
		position := text.position_at(broken, text.line_starts(broken, context.temp_allocator), offset, client.encoding)
		_, selected := testkit.request_result(client, "textDocument/selectionRange", lsp.Selection_Range_Params{document, {position}}, json.Value)
		_, completed := testkit.request_result(client, "textDocument/completion", lsp.Completion_Params{text_document = document, position = position}, json.Value)
		_, acted := testkit.request_result(client, "textDocument/codeAction", lsp.Code_Action_Params{text_document = document, range = {position, position}}, json.Value)
		if !testing.expectf(t, selected && completed && acted, "a request fails at %v for:\n%s", position, broken) {
			return
		}
	}
}
