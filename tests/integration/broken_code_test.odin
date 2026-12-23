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

@(private = "file")
METHODS :: []string {
	"textDocument/hover",
	"textDocument/signatureHelp",
	"textDocument/declaration",
	"textDocument/typeDefinition",
	"textDocument/documentHighlight",
}

@(test)
every_question_is_answered_in_code_with_missing_parts :: proc(t: ^testing.T) {
	for path in ([]string{"core/odin/parser/parser.odin", "core/fmt/fmt.odin", "base/runtime/core_builtin.odin", "core/math/linalg/general.odin", "vendor/raylib/raylib.odin"}) {
		context.allocator = context.temp_allocator
		full_path := strings.concatenate({ODIN_ROOT, "/", path})
		data, error := os.read_entire_file(full_path, context.allocator)
		if !testing.expect(t, error == nil, full_path) {
			return
		}
		code := string(data)
		client := testkit.start_in_process_server(t, {{path = "main.odin", source = {text = code}}}, testkit.default_options())
		defer testkit.disconnect(client)
		for _ in 0 ..< SAMPLES_OF_BROKEN_CODE / 5 {
			start := rand.int_max(len(code) - 200)
			broken := strings.concatenate({code[:start], code[start + rand.int_max(200):]})
			testkit.change_document(client, "main.odin", broken)
			lines := text.line_starts(broken)
			for near in ([]int{start, max(start - rand.int_max(300), 0), min(start + rand.int_max(300), len(broken))}) {
				position := text.position_at(broken, lines, near, client.encoding)
				for method in METHODS {
					_, is_answered := testkit.request_result(client, method, lsp.Text_Document_Position_Params{{testkit.uri_in(client, "main.odin")}, position}, json.Value)
					testing.expectf(t, is_answered, "%s got no answer in %s with a gap at %d", method, path, start)
				}
				params := lsp.Code_Action_Params {
					text_document = {testkit.uri_in(client, "main.odin")},
					range         = {position, position},
				}
				testkit.request_result(client, "textDocument/codeAction", params, json.Value)
			}
		}
	}
}
