package e2e_tests

import "../../src/lsp"
import "../testkit"
import "core:testing"
import "core:time"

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
every_keystroke_reaches_the_process_behind_the_pipe :: proc(t: ^testing.T) {
	client := testkit.start_server(t, "package game\n", testkit.ECHO_SERVER)
	defer testkit.stop_server(client)
	expect_text :: proc(client: ^testkit.Client, expected: string, loc := #caller_location) {
		params := lsp.Text_Document_Params{{testkit.uri_in(client, "main.odin")}}
		content, _ := testkit.request_result(client, "test/readDocument", params, string, loc)
		testing.expect_value(client.t, content, expected, loc = loc)
	}
	testkit.type_in_editor(client, `
 package game
+
+main :: proc() {}
`)
	expect_text(client, "package game\n\nmain :: proc() {}\n")
	testkit.type_in_editor(client, `
 package game
 
-main :: proc() {}
+main :: proc() { größe := 1 }
`)
	expect_text(client, "package game\n\nmain :: proc() { größe := 1 }\n")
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

@(test)
the_server_ends_although_the_editor_keeps_its_input_open :: proc(t: ^testing.T) {
	for last_words in ([]string{"", "Content-Length: 100\r\n\r\n{"}) {
		client := start_server(t, "package game\n")
		id := testkit.send_request(client, "shutdown", nil)
		_, answered := testkit.wait_for_answer(client, id)
		testing.expect(t, answered)
		testkit.notify(client, "exit", nil)
		testkit.send_bytes(client, last_words)
		started := time.tick_now()
		for !testkit.has_ended(client) && time.tick_since(started) < 5 * time.Second {
			time.sleep(time.Millisecond)
		}
		testing.expect(t, testkit.has_ended(client), "the server is still running")
		testing.expect_value(t, testkit.disconnect(client), 0)
	}
}
