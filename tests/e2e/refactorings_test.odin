package e2e_tests

import "../../src/lsp"
import "../testkit"
import "core:testing"
import "core:time"

@(private = "file")
SOURCE :: `
=== main.odin
package main

import "game"

SPEED :: 2 + 3

main :: proc() {
	game.start(SPEED * 2)
}
=== game/start.odin
package game

start :: proc(speed: int) {
	doubled := speed * 2
	print(doubled)
}

print :: proc(value: int) {}
`

@(test)
a_variable_is_extracted_and_inlined_again :: proc(t: ^testing.T) {
	client := start_server(t, SOURCE)
	defer stop_server(client)
	expect_refactoring(client, "Extract variable", name = "scaled", diff = `
=== main.odin
 package main

 import "game"

 SPEED :: 2 + 3

 main :: proc() {
-	game.start(<sel|SPEED * 2|>)
+	scaled := SPEED * 2
+	game.start(scaled)
 }
`)
}

@(test)
a_constant_is_inlined_from_unsaved_text :: proc(t: ^testing.T) {
	client := start_server(t, SOURCE)
	defer stop_server(client)
	context.allocator = client.allocator
	code := testkit.code_at(client, "main.odin")
	position := testkit.position_in(client, code, len("package main\n\nimport \"game\"\n\n"))
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, "main.odin")},
		range         = {position, position},
	}
	params.ctx.only = {lsp.REFACTOR_INLINE}
	started := time.tick_now()
	for time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
		if !testing.expect_value(t, len(actions), 1) {
			return
		}
		answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "codeAction/resolve", actions[0]))
		if answer.error == "" {
			resolved: lsp.Code_Action
			testing.expect(t, lsp.decode(answer.result, &resolved))
			edit, has_edit := resolved.edit.?
			testing.expect(t, has_edit)
			testing.expect_value(t, len(edit.changes[testkit.uri_in(client, "main.odin")]), 2)
			return
		}
		time.sleep(5 * time.Millisecond)
	}
	testing.expect(t, false, "the constant was never inlined")
}
