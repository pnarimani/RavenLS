package unit_tests

import "../../src/index"
import "../../src/lsp"
import "../../src/request"
import "../testkit"
import "core:os"
import "core:slice"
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
=== ravenls.json5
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
TWO_SYSTEMS :: `
=== main_windows.odin
package game
=== main_linux.odin
package game
=== values.odin
package game

when ODIN_OS == .Windows {
	Caption :: 1
}
=== ravenls.json5
{"target": "darwin_arm64"}
`

@(private = "file")
caption_compiles_in_each_file :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []bool {
	directory := os.dir(ctx.file.path)
	pkg := index.Package{directory = directory}
	declaration := index.Declaration{name = "Caption", path = testkit.path_in(directory, "values.odin"), pkg = pkg}
	answers := make([]bool, 2)
	answers[0] = request.compiles_here(ctx, &declaration)
	ctx.file = request.file_at(ctx, testkit.path_in(directory, "main_linux.odin"))
	answers[1] = request.compiles_here(ctx, &declaration)
	return answers
}

@(test)
what_a_file_declares_is_read_again_for_a_file_of_another_system :: proc(t: ^testing.T) {
	methods := []request.Method{request.method("test/captionCompiles", caption_compiles_in_each_file)}
	client := connect_providers_to(t, TWO_SYSTEMS, {{methods = methods}})
	defer testkit.disconnect(client)
	answers, _ := testkit.request_result(client, "test/captionCompiles", document_params(client, "main_windows.odin"), []bool)
	testing.expectf(t, slice.equal(answers, []bool{true, false}), "got %v", answers)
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
