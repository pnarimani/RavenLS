package unit_tests

import "../../src/arenas"
import "../../src/lsp"
import "../../src/request"
import "../../src/server"
import "../../src/syntax"
import "../testkit"
import "base:runtime"
import "core:mem"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"

@(private = "file")
read_document :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	return ctx.file.text
}

@(private = "file")
Path_Params :: struct {
	path: string,
}

@(private = "file")
read_path :: proc(ctx: ^request.Context, params: Path_Params) -> string {
	file := request.file_at(ctx, params.path)
	return "" if file == nil else file.text
}

@(private = "file")
count_declarations :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> int {
	return len(syntax.tree(ctx.file).decls)
}

@(private = "file")
wait_until_cancelled :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> int {
	for !request.is_cancelled(ctx) {
		thread.yield()
	}
	return 0
}

@(private = "file")
Door :: struct {
	entered, open: sync.Sema,
}

@(private = "file")
reader_door: Door

@(private = "file")
read_document_behind_a_door :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	sync.post(&reader_door.entered)
	sync.wait(&reader_door.open)
	return ctx.file.text
}

@(private = "file")
target_name :: proc(ctx: ^request.Context, params: struct {}) -> string {
	return ctx.view.settings.target.name
}

@(private = "file")
refuse :: proc(ctx: ^request.Context, params: struct {}) -> int {
	request.fail(ctx, .Request_Failed, "this cannot be done")
	return 0
}

@(private = "file")
TEST_METHODS := []request.Method {
	request.method("test/readDocument", read_document),
	request.method("test/readPath", read_path),
	request.method("test/countDeclarations", count_declarations),
	request.method("test/waitUntilCancelled", wait_until_cancelled),
	request.method("test/readBehindDoor", read_document_behind_a_door, .Answer),
	request.method("test/targetName", target_name),
	request.method("test/refuse", refuse),
}

@(private = "file")
TEST_FEATURES := []request.Feature {
	{methods = TEST_METHODS, advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^request.Client) {
		capabilities.hover_provider = true
	}},
}

@(private = "file")
test_options :: proc() -> testkit.Options {
	options := testkit.default_options()
	options.features = TEST_FEATURES
	return options
}

@(private = "file")
connect :: proc(t: ^testing.T, source: string, options: testkit.Options) -> ^testkit.Client {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(source)
	testing.expect_value(t, problem, "")
	client := testkit.connect_in_process(t, files, options)
	testkit.initialize(client, options)
	return client
}

@(private = "file")
document_params :: proc(client: ^testkit.Client, path: string) -> lsp.Text_Document_Params {
	return {{testkit.uri_in(client, path)}}
}

@(private = "file")
expect_document :: proc(client: ^testkit.Client, path, expected: string, loc := #caller_location) {
	content, ok := testkit.request_result(client, "test/readDocument", document_params(client, path), string, loc)
	if ok {
		testing.expect_value(client.t, content, expected, loc = loc)
	}
}

@(private = "file")
expect_error :: proc(client: ^testkit.Client, id: lsp.Request_Id, expected: lsp.Error_Code, loc := #caller_location) {
	answer, answered := testkit.wait_for_answer(client, id)
	if testing.expect(client.t, answered, "the request was not answered", loc = loc) {
		testing.expect_value(client.t, testkit.error_code_of(answer), expected, loc = loc)
	}
}

@(test)
the_position_encoding_is_utf8_only_when_offered :: proc(t: ^testing.T) {
	cases := []struct {offered: []string, chosen: string}{
		{{"utf-16", "utf-8"}, "utf-8"},
		{{"utf-32", "utf-16"}, "utf-16"},
		{nil, "utf-16"},
	}
	for c in cases {
		options := test_options()
		options.position_encodings = c.offered
		client := connect(t, "package game\n", options)
		defer testkit.disconnect(client)
		testing.expect_value(t, client.capabilities.position_encoding, c.chosen)
	}
}

@(test)
capabilities_follow_from_the_registered_features :: proc(t: ^testing.T) {
	with_features := connect(t, "package game\n", test_options())
	defer testkit.disconnect(with_features)
	testing.expect(t, with_features.capabilities.hover_provider)
	testing.expect(t, !with_features.capabilities.definition_provider)
	testing.expect_value(t, with_features.capabilities.text_document_sync.change, lsp.Text_Document_Sync_Kind.Incremental)

	options := test_options()
	options.features = nil
	without_features := connect(t, "package game\n", options)
	defer testkit.disconnect(without_features)
	testing.expect(t, !without_features.capabilities.hover_provider)
}

@(test)
the_lifecycle_is_enforced :: proc(t: ^testing.T) {
	client := testkit.connect_in_process(t, nil, test_options())
	expect_error(client, testkit.send_request(client, "test/targetName", nil), .Server_Not_Initialized)
	testing.expect(t, testkit.initialize(client, test_options()))
	expect_error(client, testkit.send_request(client, "initialize", struct {}{}), .Invalid_Request)

	id := testkit.send_request(client, "shutdown", nil)
	answer, answered := testkit.wait_for_answer(client, id)
	testing.expect(t, answered)
	testing.expect_value(t, answer.result, "null")
	expect_error(client, testkit.send_request(client, "test/targetName", nil), .Invalid_Request)
	testkit.notify(client, "exit", nil)
	testing.expect_value(t, testkit.disconnect(client), 0)
}

@(test)
leaving_without_shutdown_is_an_error :: proc(t: ^testing.T) {
	exited := connect(t, "package game\n", test_options())
	testkit.notify(exited, "exit", nil)
	testing.expect_value(t, testkit.disconnect(exited), 1)

	never_started := testkit.connect_in_process(t, nil, test_options())
	testing.expect_value(t, testkit.disconnect(never_started), 1)
}

@(test)
broken_messages_are_answered_and_survived :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	defer testkit.disconnect(client)

	testkit.send_raw(client, `{"id":1,`)
	expect_error(client, nil, .Parse_Error)
	testkit.send_raw(client, `[1,2]`)
	expect_error(client, nil, .Invalid_Request)
	testkit.send_raw(client, "\x00\xff\xfe")
	expect_error(client, nil, .Parse_Error)
	expect_error(client, testkit.send_request(client, "test/noSuchMethod", nil), .Method_Not_Found)
	expect_error(client, testkit.send_request(client, "test/readDocument", "text"), .Invalid_Params)
	expect_error(client, testkit.send_request(client, "test/readPath", []int{1}), .Invalid_Params)
	expect_error(client, testkit.send_request(client, "test/readDocument", document_params(client, "missing.odin")), .Invalid_Params)
	expect_error(client, testkit.send_request(client, "test/refuse", struct {}{}), .Request_Failed)

	testkit.notify(client, "$/unknown", struct {}{})
	testkit.notify(client, "textDocument/didChange", "text")
	testkit.notify(client, "textDocument/didChange", lsp.Did_Change_Params{{"file:///never/opened.odin", 1}, {{text = "a"}}})
	testkit.notify(client, "textDocument/didClose", document_params(client, "never_opened.odin"))
	expect_document(client, "main.odin", "package game\n")
}

@(test)
text_ids_are_answered_with_the_same_id :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	defer testkit.disconnect(client)
	testkit.send_raw(client, `{"jsonrpc":"2.0","id":"first","method":"test/targetName"}`)
	_, answered := testkit.wait_for_answer(client, "first")
	testing.expect(t, answered)
}

@(test)
typing_reaches_the_next_request_in_both_encodings :: proc(t: ^testing.T) {
	for encodings in ([][]string{{"utf-8"}, {"utf-16"}}) {
		options := test_options()
		options.position_encodings = encodings
		client := connect(t, "package game\n", options)
		defer testkit.disconnect(client)

		testkit.type_in_editor(client, `
 package game

-title := "größe 𝄞 日本" // old
+title := "größe 𝄞 日本!" // old
+lives := 3
`)
		expect_document(client, "main.odin", "package game\n\ntitle := \"größe 𝄞 日本!\" // old\nlives := 3\n")
		testkit.type_in_editor(client, `
 package game

-title := "größe 𝄞 日本!" // old
-lives := 3
+title := "größe 𝄡 日本!" // new
`)
		expect_document(client, "main.odin", "package game\n\ntitle := \"größe 𝄡 日本!\" // new\n")
	}
}

@(test)
several_changes_in_one_notification_build_on_each_other :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package game\n")
	testkit.send_raw(
		client,
		strings.concatenate(
			{
				`{"method":"textDocument/didChange","params":{"textDocument":{"uri":"`,
				testkit.uri_in(client, "main.odin"),
				`","version":2},"contentChanges":[{"text":"one\ntwo\n"},{"range":{"start":{"line":1,"character":3},"end":{"line":1,"character":3}},"text":"\nthree"},{"range":{"start":{"line":2,"character":0},"end":{"line":2,"character":5}},"text":"3"}]}}`,
			},
			context.temp_allocator,
		),
	)
	expect_document(client, "main.odin", "one\ntwo\n3\n")
}

@(test)
cancelled_requests_stop_and_say_so :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	defer testkit.disconnect(client)
	waiting := testkit.send_request(client, "test/waitUntilCancelled", document_params(client, "main.odin"))
	testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{i64(999)})
	testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{waiting})
	expect_error(client, waiting, .Request_Cancelled)
	testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{waiting})
	expect_document(client, "main.odin", "package game\n")
}

@(test)
typing_cancels_requests_about_the_old_text :: proc(t: ^testing.T) {
	client := connect(t, "\n=== main.odin\npackage game\n=== other.odin\npackage game\n", test_options())
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package game\n")
	testkit.open_document(client, "other.odin", "package game\n")

	about_main := testkit.send_request(client, "test/waitUntilCancelled", document_params(client, "main.odin"))
	about_other := testkit.send_request(client, "test/waitUntilCancelled", document_params(client, "other.odin"))
	testkit.change_document(client, "main.odin", "package games\n")
	expect_error(client, about_main, .Content_Modified)
	testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{about_other})
	expect_error(client, about_other, .Request_Cancelled)
}

@(test)
a_running_request_keeps_reading_the_version_it_started_with :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package before\n")
	old := testkit.send_request(client, "test/readBehindDoor", document_params(client, "main.odin"))
	sync.wait(&reader_door.entered)

	for code in ([]string{"package a\n", "package ab\n", "package after\n"}) {
		testkit.change_document(client, "main.odin", code)
		expect_document(client, "main.odin", code)
	}
	testkit.close_document(client, "main.odin")

	sync.post(&reader_door.open)
	answer, answered := testkit.wait_for_answer(client, old)
	testing.expect(t, answered)
	testing.expect_value(t, answer.result, `"package before\n"`)
}

@(test)
files_on_disk_are_reread_after_a_watched_change :: proc(t: ^testing.T) {
	client := connect(t, "\n=== main.odin\npackage game\n=== player.odin\npackage old\n", test_options())
	defer testkit.disconnect(client)

	expect_document(client, "player.odin", "package old\n")
	testkit.change_on_disk(client, "player.odin", "package new\n")
	expect_document(client, "player.odin", "package new\n")

	testkit.open_document(client, "player.odin", "package unsaved\n")
	testkit.change_on_disk(client, "player.odin", "package newer\n")
	expect_document(client, "player.odin", "package unsaved\n")
	testkit.close_document(client, "player.odin")
	expect_document(client, "player.odin", "package newer\n")
}

@(test)
saving_updates_what_other_files_see :: proc(t: ^testing.T) {
	client := connect(t, "package old\n", test_options())
	defer testkit.disconnect(client)
	expect_document(client, "main.odin", "package old\n")
	testkit.open_document(client, "main.odin", "package saved\n")
	testkit.save_document(client, "main.odin")
	testkit.close_document(client, "main.odin")
	expect_document(client, "main.odin", "package saved\n")
}

@(test)
requests_reach_every_open_file_by_path :: proc(t: ^testing.T) {
	client := connect(t, "\n=== main.odin\npackage game\n=== player.odin\npackage on_disk\n", test_options())
	defer testkit.disconnect(client)
	testkit.open_document(client, "player.odin", "package open\n")
	params := Path_Params{testkit.path_in(client.directory, "player.odin")}
	defer delete(params.path)
	content, _ := testkit.request_result(client, "test/readPath", params, string)
	testing.expect_value(t, content, "package open\n")
}

@(test)
changing_the_configuration_takes_effect_without_a_restart :: proc(t: ^testing.T) {
	client := connect(t, "\n=== odinls.json\n{\"target\": \"linux_amd64\"}\n=== main.odin\npackage game\n", test_options())
	defer testkit.disconnect(client)

	target, _ := testkit.request_result(client, "test/targetName", struct {}{}, string)
	testing.expect_value(t, target, "linux_amd64")
	testkit.change_on_disk(client, "odinls.json", `{"target": "windows_amd64"}`)
	target, _ = testkit.request_result(client, "test/targetName", struct {}{}, string)
	testing.expect_value(t, target, "windows_amd64")

	testkit.change_on_disk(client, "odinls.json", `{"target": `)
	message, shown := testkit.wait_for_call(client, .Notification, "window/showMessage")
	testing.expect(t, shown)
	testing.expect(t, strings.contains(message.params, "odinls.json is not valid JSON"))
	target, _ = testkit.request_result(client, "test/targetName", struct {}{}, string)
	testing.expect_value(t, target, "windows_amd64")
}

@(test)
file_watching_is_requested_when_the_editor_supports_it :: proc(t: ^testing.T) {
	options := test_options()
	options.watches_files = true
	client := connect(t, "package game\n", options)
	defer testkit.disconnect(client)
	call, asked := testkit.wait_for_call(client, .Request, "client/registerCapability")
	testing.expect(t, asked)
	testing.expect(t, strings.contains(call.params, "**/*.odin"))
	testing.expect(t, strings.contains(call.params, "**/odinls.json"))
	testkit.send_raw(client, `{"jsonrpc":"2.0","id":"odinls/watch","result":null}`)
	expect_document(client, "main.odin", "package game\n")
}

@(test)
leaving_stops_running_requests :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	for _ in 0 ..< 5 {
		testkit.send_request(client, "test/waitUntilCancelled", document_params(client, "main.odin"))
	}
	testkit.notify(client, "exit", nil)
	testing.expect_value(t, testkit.disconnect(client), 1)
}

@(test)
nothing_outlives_the_server :: proc(t: ^testing.T) {
	tracker: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracker, runtime.heap_allocator(), runtime.heap_allocator())
	defer mem.tracking_allocator_destroy(&tracker)

	options := test_options()
	options.allocator = mem.tracking_allocator(&tracker)
	options.worker_count = 4
	client := connect(t, "\n=== main.odin\npackage game\n=== player.odin\npackage game\n", options)
	testkit.open_document(client, "main.odin", "package game\n")
	for i in 0 ..< 200 {
		testkit.change_document(client, "main.odin", strings.concatenate({"package game\n", strings.repeat("x := 1\n", i % 7, context.temp_allocator)}, context.temp_allocator))
		waiting := testkit.send_request(client, "test/waitUntilCancelled", document_params(client, "main.odin"))
		testkit.send_request(client, "test/countDeclarations", document_params(client, "main.odin"))
		testkit.send_request(client, "test/countDeclarations", document_params(client, "player.odin"))
		if i % 3 == 0 {
			testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{waiting})
		}
		if i % 20 == 0 {
			testkit.change_on_disk(client, "player.odin", "package game\nlives := 3\n")
		}
	}
	testkit.disconnect(client)

	testing.expect_value(t, len(tracker.allocation_map), 0)
	testing.expect_value(t, len(tracker.bad_free_array), 0)
	for _, leak in tracker.allocation_map {
		testing.expectf(t, false, "%v leaked %d bytes", leak.location, leak.size)
	}
}

@(test)
arenas_are_all_returned_when_the_server_stops :: proc(t: ^testing.T) {
	counted := server.start({features = TEST_FEATURES, worker_count = 2, output = {nil, proc(data: rawptr, body: string) {}}}, runtime.heap_allocator())
	server.post(counted, `{"id":1,"method":"initialize","params":{}}`)
	server.post(counted, `{"method":"textDocument/didOpen","params":{"textDocument":{"uri":"file:///a.odin","version":1,"text":"package a"}}}`)
	server.post(counted, `{"id":2,"method":"test/countDeclarations","params":{"textDocument":{"uri":"file:///a.odin"}}}`)
	server.stop(counted)
	testing.expect_value(t, arenas.live_count(&counted.files), 0)
	testing.expect_value(t, arenas.live_count(&counted.messages), 0)
	server.destroy(counted)
}
