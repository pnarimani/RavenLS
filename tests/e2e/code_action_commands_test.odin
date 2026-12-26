package e2e_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
SOURCE :: `
package main

damage :: proc(base: int) -> int {
	return base * 2
}
`

@(test)
an_extracted_parameter_runs_no_command_while_it_cannot_be_resolved :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start_server(t, SOURCE)
	defer stop_server(client)
	code := testkit.code_at(client, "main.odin")
	testkit.open_document(client, "main.odin", code)
	start := strings.index(code, "2")
	params := lsp.Code_Action_Params{text_document = {testkit.uri_in(client, "main.odin")}, range = {testkit.position_in(client, code, start), testkit.position_in(client, code, start + 1)}}
	started := time.tick_now()
	for time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
		for action in actions {
			if action.title != "Extract parameter" {
				continue
			}
			testing.expectf(t, action.command == nil, "the action runs %v before its edit is known", action.command)
			answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "codeAction/resolve", action))
			if answer.error == "" {
				resolved: lsp.Code_Action
				testing.expect(t, lsp.decode(answer.result, &resolved))
				testing.expect(t, resolved.edit != nil, "the action is resolved without an edit")
				command, _ := resolved.command.?
				testing.expect_value(t, command.command, testkit.RENAME_COMMAND)
				return
			}
			if !testing.expectf(t, strings.contains(answer.error, "being indexed"), "unexpected failure: %s", answer.error) {
				return
			}
		}
		time.sleep(5 * time.Millisecond)
	}
	testing.expect(t, false, "the parameter could never be extracted")
}
