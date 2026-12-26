package e2e_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
SOURCE :: `
=== main.odin
package main

import "game"

main :: proc() { game.start() }
=== game/start.odin
package game

start :: proc() {}
=== game/other.odin
package game

other :: proc() { start(); start() }
`

@(private = "file")
params_at_start :: proc(client: ^testkit.Client) -> lsp.Rename_Params {
	context.allocator = client.allocator
	code := testkit.code_at(client, "main.odin")
	return {{testkit.uri_in(client, "main.odin")}, testkit.position_in(client, code, strings.index(code, "start")), "begin"}
}

@(private = "file")
rename_once_indexed :: proc(client: ^testkit.Client) -> (edit: lsp.Workspace_Edit) {
	context.allocator = client.allocator
	started := time.tick_now()
	for time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "textDocument/rename", params_at_start(client)))
		if answer.error == "" {
			testing.expect(client.t, lsp.decode(answer.result, &edit))
			return
		}
		if !testing.expectf(client.t, strings.contains(answer.error, "being indexed"), "unexpected failure: %s", answer.error) {
			return
		}
		time.sleep(5 * time.Millisecond)
	}
	testing.expect(client.t, false, "the workspace was never indexed")
	return
}

@(private = "file")
expect_edits :: proc(client: ^testkit.Client, edit: lsp.Workspace_Edit, path: string, count: int, loc := #caller_location) {
	testing.expect_value(client.t, len(edit.changes[testkit.uri_in(client, path)]), count, loc = loc)
}

@(test)
rename_reaches_files_on_disk_and_unsaved_text :: proc(t: ^testing.T) {
	client := start_server(t, SOURCE)
	defer stop_server(client)
	edit := rename_once_indexed(client)
	expect_edits(client, edit, "main.odin", 1)
	expect_edits(client, edit, "game/start.odin", 1)
	expect_edits(client, edit, "game/other.odin", 2)
	type_in_editor(client, `
=== main.odin
 package main

 import "game"

-main :: proc() { game.start() }
+main :: proc() { game.start(); game.start() }
`)
	edit = rename_once_indexed(client)
	expect_edits(client, edit, "main.odin", 2)
	expect_edits(client, edit, "game/other.odin", 2)
}

@(test)
usages_that_are_no_longer_wanted_are_cancelled :: proc(t: ^testing.T) {
	client := start_server(t, SOURCE)
	defer stop_server(client)
	_ = rename_once_indexed(client)
	rename := params_at_start(client)
	params := lsp.Reference_Params {
		text_document = rename.text_document,
		position      = rename.position,
	}
	cancelled := testkit.send_request(client, "textDocument/references", params)
	testkit.notify(client, "$/cancelRequest", struct {
		id: i64,
	}{cancelled})
	wanted := testkit.send_request(client, "textDocument/references", params)
	answer, answered := testkit.wait_for_answer(client, wanted)
	testing.expect(t, answered && answer.error == "")
	first, was_answered := testkit.wait_for_answer(client, cancelled)
	testing.expect(t, was_answered)
	testing.expect(t, first.error == "" || testkit.error_code_of(first) == .Request_Cancelled)
}

@(test)
a_refused_rename_says_why :: proc(t: ^testing.T) {
	client := start_server(t, SOURCE)
	defer stop_server(client)
	_ = rename_once_indexed(client)
	params := params_at_start(client)
	params.new_name = "other"
	answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "textDocument/rename", params))
	testing.expect_value(t, testkit.error_code_of(answer), lsp.Error_Code.Request_Failed)
	message, _ := strings.replace_all(answer.error, `\\`, "/", context.temp_allocator)
	testing.expectf(t, strings.contains(message, "already declared in game/other.odin:3"), "%s", answer.error)
}

@(test)
rename_reaches_the_program_from_a_library_file_tagged_for_it :: proc(t: ^testing.T) {
	client := start_indexed_server(t, `
=== lib/b.odin
#+build-project-name game
package lib

he<|>lp :: proc() {}
=== game/main.odin
package game

import "../lib"

main :: proc() { lib.help() }
`)
	defer stop_server(client)
	testkit.expect_rename(client, "heal", `
=== lib/b.odin
 #+build-project-name game
 package lib

-he<|>lp :: proc() {}
+heal :: proc() {}
=== game/main.odin
 package game

 import "../lib"

-main :: proc() { lib.help() }
+main :: proc() { lib.heal() }
`)
}
