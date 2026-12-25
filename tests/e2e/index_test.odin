package e2e_tests

import "../../src/lsp"
import "../probes/index_methods"
import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
start_indexed_server :: proc(t: ^testing.T, source: string) -> ^testkit.Client {
	config := strings.concatenate({"=== ravenls.json\n", testkit.odin_root_config(testkit.fixture_root(context.temp_allocator)), "\n"}, context.temp_allocator)
	client := testkit.start_server(t, strings.concatenate({source, config}, context.temp_allocator), testkit.ECHO_SERVER)
	testkit.wait_for_index(client)
	return client
}

@(private = "file")
expect_search :: proc(client: ^testkit.Client, text: string, expected: []string, loc := #caller_location) {
	started := time.tick_now()
	names := make([dynamic]string, context.temp_allocator)
	for time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		clear(&names)
		found, _ := testkit.request_result(client, "test/findSymbols", index_methods.Text_Params{text}, []index_methods.Found_Symbol, loc)
		for symbol in found {
			append(&names, strings.concatenate({testkit.document_path(client, symbol.location.uri), " ", symbol.name}, context.temp_allocator) if symbol.import_of == "" else strings.concatenate({symbol.import_of, " ", symbol.name}, context.temp_allocator))
		}
		if strings.join(names[:], "\n", context.temp_allocator) == strings.join(expected, "\n", context.temp_allocator) {
			return
		}
		time.sleep(time.Millisecond)
	}
	testing.expectf(client.t, false, "%q finds %q", text, names, loc = loc)
}

@(test)
the_binary_finds_symbols_in_unsaved_text_and_libraries :: proc(t: ^testing.T) {
	client := start_indexed_server(t, `
=== main.odin
package game

heal_player :: proc() {}
`)
	defer testkit.stop_server(client)
	expect_search(client, "heal", {"main.odin heal_player"})
	expect_search(client, "toupper", {"core:strings to_upper"})
	testkit.type_in_editor(client, `
=== main.odin
 package game
 
-heal_player :: proc() {}
+cure_player :: proc() {}
`)
	expect_search(client, "player", {"main.odin cure_player"})
	expect_search(client, "heal", {})
}

@(test)
the_binary_notices_files_that_are_renamed_on_disk :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "\n=== main.odin\npackage game\n=== player.odin\npackage game\n\nheal_player :: proc() {}\n")
	defer testkit.stop_server(client)
	expect_search(client, "heal", {"player.odin heal_player"})
	old, new := testkit.path_in(client.directory, "player.odin", context.temp_allocator), testkit.path_in(client.directory, "hero.odin", context.temp_allocator)
	testing.expect(t, os.rename(old, new) == nil)
	testkit.tell_changed_on_disk(client, "player.odin")
	testkit.tell_changed_on_disk(client, "hero.odin")
	expect_search(client, "heal", {"hero.odin heal_player"})
}

@(test)
the_binary_answers_every_search_even_when_cancelled_or_overtaken :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "\n=== main.odin\npackage game\n\nheal_player :: proc() {}\n")
	defer testkit.stop_server(client)
	ids: [100]i64
	for &id, i in ids {
		id = testkit.send_request(client, "test/findSymbols", index_methods.Text_Params{"e"})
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

@(test)
the_binary_keeps_unsaved_text_when_its_folder_is_deleted :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "\n=== main.odin\npackage main\n=== game/player.odin\npackage game\n\nheal_saved :: proc() {}\n=== game/enemy.odin\npackage game\n\nheal_enemy :: proc() {}\n")
	defer testkit.stop_server(client)
	testkit.open_document(client, "game/player.odin", "package game\n\nheal_typed :: proc() {}\n")
	mentions, _ := testkit.request_result(client, "test/findMentions", index_methods.Text_Params{"heal_typed"}, []string)
	testing.expect_value(t, len(mentions), 1)
	expect_search(client, "heal", {"game/enemy.odin heal_enemy", "game/player.odin heal_typed"})
	testing.expect(t, os.remove_all(testkit.path_in(client.directory, "game", context.temp_allocator)) == nil)
	testkit.tell_changed_on_disk(client, "game")
	expect_search(client, "heal", {"game/player.odin heal_typed"})
}

@(test)
the_binary_follows_a_changed_configuration :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "\n=== main.odin\npackage game\n\nheal_player :: proc() {}\n=== build/made.odin\npackage made\n\nheal_made :: proc() {}\n")
	defer testkit.stop_server(client)
	expect_search(client, "heal", {"build/made.odin heal_made", "main.odin heal_player"})
	root, _ := strings.replace_all(testkit.fixture_root(context.temp_allocator), `\`, "/", context.temp_allocator)
	testkit.change_on_disk(client, "ravenls.json", strings.concatenate({`{"odin_root": "`, root, `", "exclude": ["build"]}`}, context.temp_allocator))
	expect_search(client, "heal", {"main.odin heal_player"})
}

@(test)
the_binary_follows_the_folders_that_are_open :: proc(t: ^testing.T) {
	config := testkit.odin_root_config(testkit.fixture_root(context.temp_allocator))
	client := start_indexed_server(t, strings.concatenate({"\n=== main.odin\npackage main\n=== player.odin\npackage main\n\nheal_player :: proc() {}\n=== game/main.odin\npackage game\n\nheal_saved :: proc() {}\n=== game/ravenls.json\n", config, "\n"}, context.temp_allocator))
	defer testkit.stop_server(client)
	expect_search(client, "heal", {"game/main.odin heal_saved", "player.odin heal_player"})
	testkit.open_document(client, "game/main.odin", "package game\n\nheal_typed :: proc() {}\n")
	testkit.change_folders(client, added = {"game"}, removed = {""})
	expect_search(client, "heal", {"game/main.odin heal_typed"})
}
