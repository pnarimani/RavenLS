package integration_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"

@(test)
an_extraction_is_renamed_only_once_its_edit_is_resolved :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package start\n\ndamage :: proc(base: int) -> int {\n\treturn base * 2\n}\n"
	client := testkit.start_indexed_server(t, "package start\n")
	defer testkit.disconnect(client)
	testkit.open_document(client, "main_2.odin", code)
	start := strings.index(code, "2")
	params := lsp.Code_Action_Params{text_document = {testkit.uri_in(client, "main_2.odin")}, range = {testkit.position_in(client, code, start), testkit.position_in(client, code, start + 1)}}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	extractions := 0
	for action in actions {
		if action.kind != lsp.REFACTOR_EXTRACT {
			continue
		}
		extractions += 1
		testing.expectf(t, action.command == nil, "%q runs a command before its edit is known", action.title)
		resolved, _ := testkit.request_result(client, "codeAction/resolve", action, lsp.Code_Action)
		command, has_command := resolved.command.?
		testing.expectf(t, has_command && command.command == testkit.RENAME_COMMAND, "%q is resolved with %v", action.title, resolved.command)
		testing.expectf(t, resolved.edit != nil, "%q is resolved without an edit", action.title)
	}
	testing.expect_value(t, extractions, 3)
}
