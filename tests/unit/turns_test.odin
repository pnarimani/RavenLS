package unit_tests

import "../../src/lsp"
import "../../src/request"
import "../../src/server"
import "../testkit"
import "core:sync"
import "core:testing"
import "core:time"

@(private = "file")
Search_Room :: struct {
	entered, open: sync.Sema,
	inside, most:  int,
}

@(private = "file")
room: Search_Room

@(private = "file")
Waiting_Line :: struct {
	entered, open:    sync.Sema,
	holding, release: sync.Sema,
	unlimited:        int,
}

@(private = "file")
line: Waiting_Line

@(private = "file")
search_everything :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	if !request.take_turn(ctx) {
		return ""
	}
	inside := sync.atomic_add(&room.inside, 1) + 1
	sync.atomic_store(&room.most, max(inside, sync.atomic_load(&room.most)))
	sync.post(&room.entered)
	sync.wait(&room.open)
	sync.atomic_sub(&room.inside, 1)
	return ctx.file.text
}

@(private = "file")
search_one_file :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	return ctx.file.text
}

@(private = "file")
wait_until_cancelled :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> int {
	for !request.is_cancelled(ctx) {
		time.sleep(time.Millisecond)
	}
	return 0
}

@(private = "file")
search_until_cancelled :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> int {
	return wait_until_cancelled(ctx, params) if request.take_turn(ctx) else 0
}

@(private = "file")
search_in_line :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	if !request.take_turn(ctx) {
		return ""
	}
	if ctx.view.sources.budget != server.SOURCES_DURING_A_SEARCH {
		sync.atomic_add(&line.unlimited, 1)
	}
	sync.post(&line.entered)
	sync.wait(&line.open)
	return ctx.file.text
}

@(private = "file")
hold_a_worker :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	sync.post(&line.holding)
	sync.wait(&line.release)
	return ctx.file.text
}

@(private = "file")
METHODS := []request.Method {
	request.method("test/holdAWorker", hold_a_worker),
	request.method("test/searchInLine", search_in_line),
	request.method("test/searchEverything", search_everything),
	request.method("test/searchUntilCancelled", search_until_cancelled),
	request.method("test/searchOneFile", search_one_file),
	request.method("test/changeEverything", wait_until_cancelled, stale = .Cancel_For_Any_Document),
	request.method("test/changeOneFile", wait_until_cancelled),
}

@(private = "file")
FEATURES := []request.Feature{{methods = METHODS}}

@(private = "file")
expect_text :: proc(client: ^testkit.Client, id: i64, loc := #caller_location) {
	answer, answered := testkit.wait_for_answer(client, id)
	if testing.expect(client.t, answered, "the request was not answered", loc = loc) {
		testing.expect_value(client.t, testkit.error_code_of(answer), lsp.Error_Code.None, loc = loc)
	}
}

@(private = "file")
expect_taken_in :: proc(client: ^testkit.Client, document: lsp.Text_Document_Params, loc := #caller_location) {
	expect_error(client, testkit.send_request(client, "test/noSuchMethod", document), .Method_Not_Found, loc = loc)
}

@(test)
large_searches_take_turns_and_never_hold_up_a_small_one :: proc(t: ^testing.T) {
	options := testkit.default_options()
	options.features = FEATURES
	client := connect(t, "package game\n", options)
	defer testkit.disconnect(client)
	document := document_params(client, "main.odin")
	searches: [8]i64
	for &id in searches {
		id = testkit.send_request(client, "test/searchEverything", document)
	}
	sync.wait(&room.entered)
	expect_text(client, testkit.send_request(client, "test/searchOneFile", document))

	cancelled := testkit.send_request(client, "test/searchEverything", document)
	expect_text(client, testkit.send_request(client, "test/searchOneFile", document))
	testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{cancelled})
	expect_error(client, cancelled, .Request_Cancelled)

	sync.post(&room.open, len(searches))
	for id in searches {
		expect_text(client, id)
	}
	testing.expect_value(t, room.most, 1)
}

@(test)
a_change_to_any_document_ends_a_request_that_changes_all_of_them :: proc(t: ^testing.T) {
	options := testkit.default_options()
	options.features = FEATURES
	client := connect(t, "\n=== main.odin\npackage game\n=== other.odin\npackage game\n", options)
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package game\n")
	testkit.open_document(client, "other.odin", "package game\n")

	everything := testkit.send_request(client, "test/changeEverything", document_params(client, "main.odin"))
	one_file := testkit.send_request(client, "test/changeOneFile", document_params(client, "main.odin"))
	testkit.change_document(client, "other.odin", "package games\n")
	expect_error(client, everything, .Content_Modified)
	testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{one_file})
	expect_error(client, one_file, .Request_Cancelled)
}

@(test)
a_search_that_is_cancelled_when_its_turn_comes_passes_the_turn_on :: proc(t: ^testing.T) {
	options := testkit.default_options()
	options.features = FEATURES
	options.worker_count = 2
	client := connect(t, "package game\n", options)
	defer testkit.disconnect(client)
	document := document_params(client, "main.odin")
	first := testkit.send_request(client, "test/searchInLine", document)
	sync.wait(&line.entered)
	second := testkit.send_request(client, "test/searchInLine", document)
	third := testkit.send_request(client, "test/searchInLine", document)
	expect_text(client, testkit.send_request(client, "test/searchOneFile", document))

	holder := testkit.send_request(client, "test/holdAWorker", document)
	sync.wait(&line.holding)
	next_holder := testkit.send_request(client, "test/holdAWorker", document)
	expect_taken_in(client, document)
	sync.post(&line.open)
	expect_text(client, first)
	sync.wait(&line.holding)
	testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{second})
	expect_taken_in(client, document)
	sync.post(&line.release, 2)
	expect_text(client, holder)
	expect_text(client, next_holder)
	expect_error(client, second, .Request_Cancelled)
	sync.post(&line.open)
	expect_text(client, third)
	testing.expect_value(t, sync.atomic_load(&line.unlimited), 0)
}

@(test)
the_server_stops_while_large_searches_wait :: proc(t: ^testing.T) {
	options := testkit.default_options()
	options.features = FEATURES
	client := connect(t, "package game\n", options)
	document := document_params(client, "main.odin")
	for _ in 0 ..< 6 {
		testkit.send_request(client, "test/searchUntilCancelled", document)
	}
	expect_text(client, testkit.send_request(client, "test/searchOneFile", document))
	testkit.disconnect(client)
}
