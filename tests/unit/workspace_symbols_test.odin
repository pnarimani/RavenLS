package unit_tests

import "../../src/features/workspace_symbols"
import "../../src/lsp"
import "../../src/request"
import "../testkit"
import "core:testing"

@(test)
a_search_shows_where_each_symbol_belongs :: proc(t: ^testing.T) {
	client := start_indexed_server(t, `
package game

upper_limit :: 10
Upper :: struct {}
@(deprecated = "use Upper")
größe_upper: int
`)
	defer testkit.disconnect(client)
	expect_symbol_search(client, "upper", {
		"struct game.Upper",
		"constant game.upper_limit",
		"variable game.größe_upper (deprecated)",
		"function strings.to_upper",
	})
	expect_symbol_search(client, "strings.upper", {"function strings.to_upper"})
	expect_symbol_search(client, "json.Value", {"struct json.Value"})
}

@(test)
an_empty_search_shows_the_own_code :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "package game\n\nheal :: proc() {}\n")
	defer testkit.disconnect(client)
	expect_symbol_search(client, "", {"function game.heal"})
}

@(test)
a_search_before_the_index_exists_finds_nothing :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("package game\n\nheal :: proc() {}\n")
	client := testkit.start_in_process_server(t, files, testkit.default_options())
	defer testkit.disconnect(client)
	expect_symbol_search(client, "heal", {})
	testing.expect(t, client.capabilities.workspace_symbol_provider)
	id := testkit.send_request(client, "workspace/symbol", struct {}{})
	answer, _ := testkit.wait_for_answer(client, id)
	testing.expect_value(t, answer.result, "[]")
}

@(test)
a_search_returns_the_best_matches_only :: proc(t: ^testing.T) {
	source := make([dynamic]byte, context.temp_allocator)
	append(&source, "package game\n\n")
	for _ in 0 ..< 400 {
		append(&source, "heal_")
		append(&source, "x :: proc() {}\n")
	}
	append(&source, "heal :: proc() {}\n")
	client := start_indexed_server(t, string(source[:]))
	defer testkit.disconnect(client)
	symbols, _ := testkit.request_result(client, "workspace/symbol", lsp.Workspace_Symbol_Params{"heal"}, []lsp.Workspace_Symbol)
	if testing.expect_value(t, len(symbols), 200) {
		testing.expect_value(t, symbols[0].name, "heal")
	}
}

@(test)
searches_leave_a_worker_free_for_typing :: proc(t: ^testing.T) {
	for method in workspace_symbols.FEATURE.methods {
		testing.expect_value(t, method.speed, request.Speed.Slow)
	}
}
