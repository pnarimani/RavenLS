package e2e_tests

import "../../src/lsp"
import "../testkit"
import "core:testing"

@(test)
the_binary_starts_edits_and_shuts_down_cleanly :: proc(t: ^testing.T) {
	client := testkit.start_server(t, "package game\n")
	defer testkit.stop_server(client)
	testing.expect_value(t, client.capabilities.position_encoding, "utf-8")
	testkit.type_in_editor(client, `
 package game
+
+main :: proc() {}
`)
}

@(test)
the_binary_answers_unknown_requests_and_survives_garbage :: proc(t: ^testing.T) {
	client := testkit.start_server(t, "package game\n")
	defer testkit.stop_server(client)
	testkit.send_bytes(client, "Content-Length: nonsense\r\n\r\n{\"half\":")
	testkit.send_bytes(client, "Content-Length: 3\r\n\r\n{\"a")
	broken, answered := testkit.wait_for_answer(client, nil)
	testing.expect(t, answered)
	testing.expect_value(t, testkit.error_code_of(broken), lsp.Error_Code.Parse_Error)

	id := testkit.send_request(client, "test/noSuchMethod", struct {}{})
	unknown, unknown_answered := testkit.wait_for_answer(client, id)
	testing.expect(t, unknown_answered)
	testing.expect_value(t, testkit.error_code_of(unknown), lsp.Error_Code.Method_Not_Found)
}

@(test)
the_binary_leaves_when_the_editor_disappears :: proc(t: ^testing.T) {
	client := testkit.start_server(t, "package game\n")
	testing.expect_value(t, testkit.disconnect(client), 1)
}

@(test)
the_binary_keeps_up_with_fast_typing :: proc(t: ^testing.T) {
	client := testkit.start_server(t, "package game\n")
	defer testkit.stop_server(client)
	code := make([dynamic]byte, context.temp_allocator)
	append(&code, "package game\n")
	for _ in 0 ..< 2_000 {
		append(&code, "x")
		testkit.change_document(client, "main.odin", string(code[:]))
	}
	id := testkit.send_request(client, "test/noSuchMethod", struct {}{})
	_, answered := testkit.wait_for_answer(client, id)
	testing.expect(t, answered)
}
