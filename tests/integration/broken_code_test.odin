package integration_tests

import "../../src/lsp"
import "../../src/text"
import "../testkit"
import "core:encoding/json"
import "core:math/rand"
import "core:os"
import "core:strings"
import "core:testing"

SAMPLES_OF_BROKEN_CODE :: #config(SAMPLES_OF_BROKEN_CODE, 60)

@(private = "file", rodata)
libraries := []string{"core/odin/parser/parser.odin", "core/fmt/fmt.odin", "base/runtime/core_builtin.odin", "core/math/linalg/general.odin", "vendor/raylib/raylib.odin"}

@(private = "file", rodata)
questions_about_a_place := []string{"textDocument/hover", "textDocument/signatureHelp", "textDocument/definition", "textDocument/declaration", "textDocument/typeDefinition", "textDocument/documentHighlight"}

@(private = "file", rodata)
scraps := []string{"{", "}", "(", ")", "[", "\"", "`", "'", "/*", "*/", "//", "import \"", "import", "foreign import x {", "when", "else", "#load(\"", "struct {", "enum", "union {", "case", ":", "::", "@(", "é", "\r\n", "\n", ",", "proc", "using", "\\", ".", "\x00"}

@(test)
every_request_survives_broken_code :: proc(t: ^testing.T) {
	path, _ := os.join_path({ODIN_ROOT, "core/net/url.odin"}, context.temp_allocator)
	original, _ := os.read_entire_file(path, context.temp_allocator)
	head := "package net\n\nimport \"core:fmt\" // text\nimport \"../shapes\"\nforeign import lib { \"system:a\", \"b.a\" }\n\n@(test)\nCOLOR :: enum u8 { Red = 1, Blue }\nShape :: union { int }\nFlags :: bit_field u8 { a: int | 1 }\nwhen ODIN_DEBUG { LOGO :: #load(\"a.png\") } else { x := [?]int{1, 2} }\n"
	code := strings.concatenate({head, string(original)}, context.temp_allocator)
	client := start_indexed_server(t, "package start\n")
	defer testkit.disconnect(client)
	testkit.open_document(client, "main_2.odin", code)
	for round in 0 ..< 400 {
		broken := code
		for _ in 0 ..< 1 + round % 3 {
			at := rand.int_max(1 + (len(broken) if round % 2 == 0 else min(len(head), len(broken))))
			end := min(len(broken), at + rand.int_max(12))
			scrap := scraps[rand.int_max(len(scraps))]
			broken = strings.concatenate({broken[:at], scrap, broken[end:] if round % 5 != 0 else ""}, context.temp_allocator)
			broken = strings.to_valid_utf8(broken, "?", context.temp_allocator)
		}
		offset := rand.int_max(1 + (len(broken) if round % 2 == 0 else min(len(head), len(broken))))
		if !ask_about(client, broken, offset) {
			return
		}
	}
}

@(test)
every_request_survives_files_without_code :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "package start\n")
	defer testkit.disconnect(client)
	testkit.open_document(client, "main_2.odin", "package start\n")
	for code in ([]string{"", "\n", " ", "\n\n\n", "\t\n \n", "\r\n\r\n", "\ufeff", "// a", "/*", "package", "package ", "import", "\"", "\n\""}) {
		for offset in 0 ..= len(code) {
			ask_about(client, code, offset)
		}
	}
}

@(test)
every_request_survives_a_gap_in_a_library :: proc(t: ^testing.T) {
	for library in libraries {
		path, _ := os.join_path({ODIN_ROOT, library}, context.temp_allocator)
		original, _ := os.read_entire_file(path, context.temp_allocator)
		code := string(original)
		client := start_indexed_server(t, "package start\n")
		defer testkit.disconnect(client)
		testkit.open_document(client, "main_2.odin", code)
		for _ in 0 ..< SAMPLES_OF_BROKEN_CODE / len(libraries) {
			start := rand.int_max(len(code) - 200)
			broken := strings.concatenate({code[:start], code[start + rand.int_max(200):]}, context.temp_allocator)
			broken = strings.to_valid_utf8(broken, "?", context.temp_allocator)
			for offset in ([]int{start, max(start - rand.int_max(300), 0), start + rand.int_max(300)}) {
				if !ask_about(client, broken, min(offset, len(broken))) {
					return
				}
			}
		}
	}
}

@(private = "file")
ask_about :: proc(client: ^testkit.Client, code: string, offset: int) -> bool {
	testkit.change_document(client, "main_2.odin", code)
	document := lsp.Text_Document_Identifier{testkit.uri_in(client, "main_2.odin")}
	position := text.position_at(code, text.line_starts(code, context.temp_allocator), offset, client.encoding)
	all_answered := true
	for method in ([]string{"textDocument/documentSymbol", "textDocument/foldingRange", "textDocument/documentLink"}) {
		_, answered := testkit.request_result(client, method, lsp.Text_Document_Params{document}, json.Value)
		all_answered &&= answered
	}
	for method in questions_about_a_place {
		_, answered := testkit.request_result(client, method, lsp.Text_Document_Position_Params{document, position}, json.Value)
		all_answered &&= answered
	}
	_, selected := testkit.request_result(client, "textDocument/selectionRange", lsp.Selection_Range_Params{document, {position}}, json.Value)
	_, completed := testkit.request_result(client, "textDocument/completion", lsp.Completion_Params{text_document = document, position = position}, json.Value)
	_, acted := testkit.request_result(client, "textDocument/codeAction", lsp.Code_Action_Params{text_document = document, range = {position, position}}, json.Value)
	all_answered &&= selected && completed && acted
	testing.expectf(client.t, all_answered, "a request fails at %v for:\n%s", position, code)
	return all_answered
}
