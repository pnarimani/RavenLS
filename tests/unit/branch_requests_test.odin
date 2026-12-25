package unit_tests

import "../../src/lsp"
import "../../src/request"
import "../testkit"
import "core:sync"
import "core:testing"
import "core:time"

@(private = "file")
BRANCHED_PROJECT :: `
=== main.odin
package game

when ODIN_OS != .Darwin {
	caption := 1
}
=== ravenls.json
{"target": "darwin_arm64"}
`

@(private = "file")
Searches :: struct {
	turned, unturned: int,
}

@(private = "file")
searches: Searches

@(private = "file")
Waiting_Reader :: struct {
	first:         ^request.Context,
	entered:       sync.Sema,
	was_cancelled: bool,
}

@(private = "file")
reader: Waiting_Reader

@(private = "file")
search_for_an_offer :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	if request.take_turn(ctx) {
		sync.atomic_add(&searches.turned if ctx.has_turn else &searches.unturned, 1)
	}
	return nil
}

@(private = "file")
search_until_cancelled_in_another_build :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
	if reader.first == nil {
		reader.first = ctx
	}
	if reader.first == ctx {
		return nil
	}
	sync.post(&reader.entered)
	for started := time.tick_now(); time.tick_since(started) < 2 * time.Second && !request.is_cancelled(ctx); {
		time.sleep(time.Millisecond)
	}
	sync.atomic_store(&reader.was_cancelled, request.is_cancelled(ctx))
	return nil
}

@(private = "file")
actions_in_the_branch :: proc(client: ^testkit.Client) -> lsp.Code_Action_Params {
	return {text_document = document_params(client, "main.odin").text_document, range = {{3, 1}, {3, 1}}}
}

@(test)
another_build_is_not_searched_before_the_request_has_its_turn :: proc(t: ^testing.T) {
	client := connect_providers_to(t, BRANCHED_PROJECT, {{code_actions = {offer = search_for_an_offer}}})
	defer testkit.disconnect(client)
	testkit.request_result(client, "textDocument/codeAction", actions_in_the_branch(client), []lsp.Code_Action)
	testing.expect(t, sync.atomic_load(&searches.turned) > 1, "no other build was searched")
	testing.expect_value(t, sync.atomic_load(&searches.unturned), 0)
}

@(test)
cancelling_a_request_reaches_the_search_of_another_build :: proc(t: ^testing.T) {
	client := connect_providers_to(t, BRANCHED_PROJECT, {{code_actions = {offer = search_until_cancelled_in_another_build}}})
	defer testkit.disconnect(client)
	id := testkit.send_request(client, "textDocument/codeAction", actions_in_the_branch(client))
	sync.wait(&reader.entered)
	testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{id})
	expect_error(client, id, .Request_Cancelled)
	testing.expect(t, sync.atomic_load(&reader.was_cancelled), "the other build went on searching")
}
