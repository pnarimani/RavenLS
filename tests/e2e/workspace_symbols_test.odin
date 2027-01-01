package e2e_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
start_with_libraries :: proc(t: ^testing.T, source: string) -> ^testkit.Client {
	root := testkit.odin_root_config(testkit.fixture_root(context.temp_allocator))
	return start_server(t, strings.concatenate({source, "=== ravenls.json5\n", root, "\n"}, context.temp_allocator))
}

@(test)
the_binary_finds_new_names_in_the_workspace :: proc(t: ^testing.T) {
	client := start_with_libraries(t, `
=== main.odin
package game

heal_player :: proc() {}
`)
	defer stop_server(client)
	expect_symbol_search(client, "heal", {"function game.heal_player"})
	expect_symbol_search(client, "strings.upper", {"function strings.to_upper"})
	type_in_editor(client, `
=== main.odin
 package game
 
-heal_player :: proc() {}
+cure_player :: proc() {}
`)
	expect_symbol_search(client, "player", {"function game.cure_player"})
}

@(test)
the_binary_answers_every_symbol_search_even_if_the_editor_gives_up :: proc(t: ^testing.T) {
	client := start_with_libraries(t, "\n=== main.odin\npackage game\n\nheal_player :: proc() {}\n")
	defer stop_server(client)
	ids: [60]i64
	for &id, i in ids {
		id = testkit.send_request(client, "workspace/symbol", lsp.Workspace_Symbol_Params{"e"})
		if i % 2 == 0 {
			testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{id})
		}
	}
	#reverse for id, i in ids {
		answer, answered := testkit.wait_for_answer(client, id)
		testing.expect(t, answered)
		if answer.error != "" {
			testing.expect_value(t, testkit.error_code_of(answer), lsp.Error_Code.Request_Cancelled)
			testing.expect(t, i % 2 == 0, "a search failed that nobody cancelled")
		}
	}
}
