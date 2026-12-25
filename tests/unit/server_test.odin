package unit_tests

import "../../src/arenas"
import "../../src/cancellation"
import "../../src/index"
import "../../src/lsp"
import "../../src/request"
import "../../src/sema"
import "../../src/server"
import "../../src/service"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "base:runtime"
import "core:mem"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"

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
slow_door: Door

@(private = "file")
read_document_behind_a_slow_door :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	sync.post(&slow_door.entered)
	sync.wait(&slow_door.open)
	return ctx.file.text
}

@(private = "file")
document_version :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> int {
	return ctx.file.version
}

@(private = "file")
read_while_it_changes :: proc(ctx: ^request.Context, params: Path_Params) -> []string {
	texts := make([dynamic]string)
	append(&texts, request.file_at(ctx, params.path).text)
	_ = os.write_entire_file(params.path, "package changed\n")
	append(&texts, request.file_at(ctx, params.path).text)
	request.visit_files(ctx, {params.path}, &texts, proc(ctx: ^request.Context, file: ^syntax.File, texts: ^[dynamic]string) {
		append(texts, strings.clone(file.text))
	})
	return texts[:]
}

@(private = "file")
Package_Contents :: struct {
	texts:      []string,
	kept_files: int,
	listed:     int,
}

@(private = "file")
package_contents :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> Package_Contents {
	texts := make([dynamic]string)
	held_before := len(ctx.files.held)
	paths := request.package_files(ctx, os.dir(ctx.file.path))
	request.visit_files(ctx, paths, &texts, proc(ctx: ^request.Context, file: ^syntax.File, texts: ^[dynamic]string) {
		append(texts, strings.clone(file.text))
	})
	return {texts[:], len(ctx.files.held) - held_before, len(paths)}
}

@(private = "file")
package_uris :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []string {
	uris := make([dynamic]string)
	for path in request.package_files(ctx, os.dir(ctx.file.path)) {
		append(&uris, request.location_of(ctx, request.file_at(ctx, path), 0, 0).uri)
	}
	return uris[:]
}

@(private = "file")
knows_declaration :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []string {
	names := make([dynamic]string)
	for symbol in sema.names_in_package(&ctx.resolver, sema.package_in(&ctx.resolver, os.dir(ctx.file.path))) {
		append(&names, symbol.name)
	}
	slice.sort(names[:])
	return names[:]
}

@(private = "file")
Unwritable :: struct {
	callback: proc(),
}

@(private = "file")
return_a_procedure :: proc(ctx: ^request.Context, params: struct {}) -> Unwritable {
	return {proc() {}}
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
read_after_trimming :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	directory := strings.clone(os.dir(ctx.file.path))
	workspace.limit_sources(ctx.view.sources, 1)
	sema.trim(&ctx.resolver, 0)
	for name in ([]string{"other.odin", "third.odin"}) {
		request.file_at(ctx, testkit.path_in(directory, name))
	}
	return ctx.file.text
}

@(private = "file")
TEST_METHODS := []request.Method {
	request.method("test/readDocument", read_document),
	request.method("test/readPath", read_path),
	request.method("test/readAfterTrimming", read_after_trimming),
	request.method("test/countDeclarations", count_declarations),
	request.method("test/waitUntilCancelled", wait_until_cancelled),
	request.method("test/readBehindDoor", read_document_behind_a_door, .Answer),
	request.method("test/slowRead", read_document_behind_a_slow_door, speed = .Slow),
	request.method("test/documentVersion", document_version),
	request.method("test/packageContents", package_contents),
	request.method("test/readWhileItChanges", read_while_it_changes),
	request.method("test/packageUris", package_uris),
	request.method("test/declarations", knows_declaration),
	request.method("test/unwritable", return_a_procedure),
	request.method("test/targetName", target_name),
	request.method("test/refuse", refuse),
}

@(private = "file")
TEST_FEATURES := []request.Feature {
	{methods = TEST_METHODS, advertise = proc(capabilities: ^lsp.Server_Capabilities, client: ^lsp.Client) {
		capabilities.hover_provider = true
	}},
}

@(private = "file")
test_options :: proc() -> testkit.Options {
	options := testkit.default_options()
	options.features = TEST_FEATURES
	return options
}

connect :: proc(t: ^testing.T, source: string, options: testkit.Options) -> ^testkit.Client {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(source)
	testing.expect_value(t, problem, "")
	client := testkit.connect_in_process(t, files, options)
	testkit.initialize(client, options)
	return client
}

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
a_reported_change_counts_even_if_the_file_looks_the_same :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	defer testkit.disconnect(client)
	path := testkit.path_in(client.directory, "main.odin", context.temp_allocator)
	long_ago := time.unix(1_000_000_000, 0)
	_ = os.change_times(path, long_ago, long_ago)
	expect_document(client, "main.odin", "package game\n")

	testkit.write_file(client.directory, "main.odin", "package fame\n")
	_ = os.change_times(path, long_ago, long_ago)
	events := []lsp.File_Event{{testkit.uri_in(client, "main.odin"), .Changed}}
	testkit.notify(client, "workspace/didChangeWatchedFiles", lsp.Did_Change_Watched_Files_Params{events})
	expect_document(client, "main.odin", "package fame\n")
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
	client := connect(t, "\n=== ravenls.json\n{\"target\": \"linux_amd64\"}\n=== main.odin\npackage game\n", test_options())
	defer testkit.disconnect(client)

	target, _ := testkit.request_result(client, "test/targetName", struct {}{}, string)
	testing.expect_value(t, target, "linux_amd64")
	testkit.change_on_disk(client, "ravenls.json", `{"target": "windows_amd64"}`)
	target, _ = testkit.request_result(client, "test/targetName", struct {}{}, string)
	testing.expect_value(t, target, "windows_amd64")

	testkit.change_on_disk(client, "ravenls.json", `{"target": `)
	message, shown := testkit.wait_for_call(client, .Notification, "window/showMessage")
	testing.expect(t, shown)
	testing.expect(t, strings.contains(message.params, "ravenls.json is not valid JSON"))
	target, _ = testkit.request_result(client, "test/targetName", struct {}{}, string)
	testing.expect_value(t, target, "windows_amd64")
}

@(private = "file")
expect_target :: proc(client: ^testkit.Client, expected: string, loc := #caller_location) {
	target, _ := testkit.request_result(client, "test/targetName", struct {}{}, string, loc)
	testing.expect_value(client.t, target, expected, loc = loc)
}

@(test)
settings_follow_the_folders_that_are_open :: proc(t: ^testing.T) {
	client := connect(t, "\n=== first/ravenls.json\n{\"target\": \"linux_arm64\"}\n=== second/ravenls.json\n{\"target\": \"windows_amd64\"}\n=== second/main.odin\npackage saved\n", test_options())
	defer testkit.disconnect(client)
	testing.expect(t, client.capabilities.workspace.workspace_folders.supported)
	testing.expect(t, client.capabilities.workspace.workspace_folders.change_notifications)
	own_target := workspace.host_target().name
	expect_target(client, own_target)

	testkit.change_folders(client, added = {"second"})
	expect_target(client, "windows_amd64")
	testkit.open_document(client, "second/main.odin", "package unsaved\n")
	testkit.change_folders(client, added = {"first"}, removed = {"second"})
	expect_target(client, "linux_arm64")
	expect_document(client, "second/main.odin", "package unsaved\n")
	testkit.change_folders(client, removed = {"first", "never_added"})
	expect_target(client, own_target)
}

@(test)
a_new_folder_counts_even_if_its_configuration_is_broken :: proc(t: ^testing.T) {
	client := connect(t, "\n=== ravenls.json\n{\"target\": \"linux_arm64\"}\n=== broken/ravenls.json\n{\"target\":\n", test_options())
	defer testkit.disconnect(client)
	expect_target(client, "linux_arm64")
	testkit.change_folders(client, added = {"broken"}, removed = {""})
	expect_target(client, workspace.host_target().name)
	message, shown := testkit.wait_for_call(client, .Notification, "window/showMessage")
	testing.expect(t, shown)
	testing.expect(t, strings.contains(message.params, "ravenls.json is not valid JSON"))
}

@(test)
file_watching_is_requested_when_the_editor_supports_it :: proc(t: ^testing.T) {
	options := test_options()
	options.watches_files = true
	client := connect(t, "package game\n", options)
	defer testkit.disconnect(client)
	call, asked := testkit.wait_for_call(client, .Request, "client/registerCapability")
	testing.expect(t, asked)
	testing.expect(t, strings.contains(call.params, `{"globPattern":"**/*.odin"}`), "the editor would not report every change")
	testing.expect(t, strings.contains(call.params, `{"globPattern":"**/ravenls.json"}`), "the editor would not report every change")
	testing.expect(t, strings.contains(call.params, `{"globPattern":"**/*","kind":5}`), "nobody would tell us that a folder is gone")
	testkit.send_raw(client, `{"jsonrpc":"2.0","id":"ravenls/watch","result":null}`)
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
			testkit.change_folders(client, added = {"extra"} if i % 40 == 0 else nil, removed = {"extra"} if i % 40 != 0 else nil)
		}
	}
	testkit.disconnect(client)

	testing.expect_value(t, len(tracker.allocation_map), 0)
	testing.expect_value(t, len(tracker.bad_free_array), 0)
	for _, leak in tracker.allocation_map {
		testing.expectf(t, false, "%v leaked %d bytes", leak.location, leak.size)
	}
}

@(private = "file")
publisher := service.Service {
	name = "publisher",
	start = proc(host: ^service.Host) -> rawptr {
		return host
	},
	settings_changed = proc(data: rawptr, owner: ^service.Owner, settings: ^workspace.Settings) {
		host := (^service.Host)(data)
		for _ in 0 ..< 3 {
			service.publish_index(owner, index.create(host.index_pool, nil))
			_ = service.current_view(owner)
		}
	},
	stop = proc(data: rawptr) {},
}

@(test)
arenas_are_all_returned_when_the_server_stops :: proc(t: ^testing.T) {
	counted := server.start({features = TEST_FEATURES, services = {publisher}, worker_count = 2, output = {nil, proc(data: rawptr, body: string) {}}}, runtime.heap_allocator())
	server.post(counted, `{"id":1,"method":"initialize","params":{}}`)
	server.post(counted, `{"method":"textDocument/didOpen","params":{"textDocument":{"uri":"file:///a.odin","version":1,"text":"package a"}}}`)
	server.post(counted, `{"id":2,"method":"test/countDeclarations","params":{"textDocument":{"uri":"file:///a.odin"}}}`)
	server.stop(counted)
	testing.expect_value(t, arenas.live_count(&counted.files), 0)
	testing.expect_value(t, arenas.live_count(&counted.messages), 0)
	testing.expect_value(t, arenas.live_count(&counted.listings), 0)
	testing.expect_value(t, arenas.live_count(&counted.indexes), 0)
	server.destroy(counted)
}

@(test)
a_document_request_must_name_a_document :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	defer testkit.disconnect(client)
	expect_error(client, testkit.send_request(client, "test/readDocument", nil), .Invalid_Params)
	expect_error(client, testkit.send_request(client, "test/readDocument", struct {}{}), .Invalid_Params)
	expect_error(client, testkit.send_request(client, "test/readDocument", lsp.Text_Document_Params{}), .Invalid_Params)
	testkit.send_raw(client, `{"id":77,"method":"test/readDocument"}`)
	expect_error(client, i64(77), .Invalid_Params)
	expect_document(client, "main.odin", "package game\n")
}

@(test)
a_result_that_cannot_be_written_is_an_internal_error :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	defer testkit.disconnect(client)
	expect_error(client, testkit.send_request(client, "test/unwritable", struct {}{}), .Internal_Error)
}

@(test)
closing_a_document_cancels_requests_about_it :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package game\n")
	waiting := testkit.send_request(client, "test/waitUntilCancelled", document_params(client, "main.odin"))
	testkit.close_document(client, "main.odin")
	expect_error(client, waiting, .Content_Modified)
}

@(test)
requests_see_the_version_the_editor_sent :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package game\n")
	testkit.change_document(client, "main.odin", "package games\n")
	testkit.change_document(client, "main.odin", "package gamer\n")
	version, _ := testkit.request_result(client, "test/documentVersion", document_params(client, "main.odin"), int)
	testing.expect_value(t, version, 3)
}

@(private = "file")
expect_package :: proc(client: ^testkit.Client, path: string, expected: []string, loc := #caller_location) {
	contents, _ := testkit.request_result(client, "test/packageContents", document_params(client, path), Package_Contents, loc)
	testing.expectf(client.t, slice.equal(contents.texts, expected), "expected %q, got %q", expected, contents.texts, loc = loc)
	testing.expect_value(client.t, contents.kept_files, 0, loc = loc)
	testing.expect_value(client.t, contents.listed, len(expected), loc = loc)
}

@(test)
a_package_consists_of_saved_and_unsaved_files :: proc(t: ^testing.T) {
	client := connect(t, "\n=== b.odin\npackage b\n=== z.odin\npackage z\n", test_options())
	defer testkit.disconnect(client)
	expect_package(client, "b.odin", {"package b\n", "package z\n"})

	testkit.open_document(client, "a.odin", "package unsaved\n")
	testkit.open_document(client, "z.odin", "package edited\n")
	expect_package(client, "b.odin", {"package unsaved\n", "package b\n", "package edited\n"})

	testkit.close_document(client, "a.odin")
	testkit.close_document(client, "z.odin")
	expect_package(client, "b.odin", {"package b\n", "package z\n"})

	testkit.change_on_disk(client, "c.odin", "package created\n")
	expect_package(client, "b.odin", {"package b\n", "package created\n", "package z\n"})
}

@(test)
the_resolver_knows_what_the_current_text_declares :: proc(t: ^testing.T) {
	client := connect(t, "package game\n\nheal :: proc() {}\n", test_options())
	defer testkit.disconnect(client)
	testkit.type_in_editor(client, `
 package game
 
 heal :: proc() {}
+lives, score := 3, 0
`)
	names, _ := testkit.request_result(client, "test/declarations", document_params(client, "main.odin"), []string)
	testing.expectf(t, slice.equal(names, []string{"heal", "lives", "score"}), "got %q", names)
}

@(test)
slow_requests_leave_room_for_quick_ones :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	defer testkit.disconnect(client)
	waiting: [6]i64
	for &id in waiting {
		id = testkit.send_request(client, "test/slowRead", document_params(client, "main.odin"))
	}
	sync.wait(&slow_door.entered)
	expect_document(client, "main.odin", "package game\n")
	sync.post(&slow_door.open, len(waiting))
	for id in waiting {
		_, answered := testkit.wait_for_answer(client, id)
		testing.expect(t, answered)
	}
}

@(test)
text_that_is_not_utf8_does_not_make_the_document_drift :: proc(t: ^testing.T) {
	for encodings in ([][]string{{"utf-8"}, {"utf-16"}}) {
		options := test_options()
		options.position_encodings = encodings
		client := connect(t, "package game\n", options)
		defer testkit.disconnect(client)
		testkit.open_document(client, "main.odin", "ab\n")
		change :: proc(client: ^testkit.Client, version, start, end: string, text: string) {
			testkit.send_raw(
				client,
				strings.concatenate(
					{
						`{"method":"textDocument/didChange","params":{"textDocument":{"uri":"`,
						testkit.uri_in(client, "main.odin"),
						`","version":`,
						version,
						`},"contentChanges":[{"range":{"start":{"line":0,"character":`,
						start,
						`},"end":{"line":0,"character":`,
						end,
						`}},"text":"`,
						text,
						`"}]}}`,
					},
					context.temp_allocator,
				),
			)
		}
		change(client, "2", "1", "1", "\xffcd")
		change(client, "3", "4", "5", "!")
		expect_document(client, "main.odin", "a?cd!\n")
	}
}

@(test)
too_many_waiting_requests_are_refused_and_the_server_recovers :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", test_options())
	defer testkit.disconnect(client)
	params := document_params(client, "main.odin")
	first := testkit.send_request(client, "test/waitUntilCancelled", params)
	for _ in 1 ..< 10_000 {
		testkit.send_request(client, "test/waitUntilCancelled", params)
	}
	expect_error(client, testkit.send_request(client, "test/waitUntilCancelled", params), .Request_Failed)
	for id in first ..< first + 10_000 {
		testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{id})
	}
	expect_error(client, first + 9_999, .Request_Cancelled)
	expect_document(client, "main.odin", "package game\n")
}

@(private = "file")
Overlap :: struct {
	writers:    int,
	overlapped: bool,
	answers:    sync.Sema,
}

@(test)
answers_are_written_one_at_a_time :: proc(t: ^testing.T) {
	overlap: Overlap
	write :: proc(data: rawptr, body: string) {
		overlap := (^Overlap)(data)
		if sync.atomic_add(&overlap.writers, 1) != 0 {
			sync.atomic_store(&overlap.overlapped, true)
		}
		for _ in 0 ..< 20 {
			thread.yield()
		}
		sync.atomic_sub(&overlap.writers, 1)
		sync.post(&overlap.answers)
	}
	running := server.start({features = TEST_FEATURES, worker_count = 4, output = {&overlap, write}}, runtime.heap_allocator())
	server.post(running, `{"id":1,"method":"initialize","params":{}}`)
	for _ in 0 ..< 200 {
		server.post(running, `{"id":2,"method":"test/targetName"}`)
	}
	for _ in 0 ..< 201 {
		sync.wait(&overlap.answers)
	}
	server.finish(running)
	testing.expect(t, !overlap.overlapped)
}

@(test)
a_linked_workspace_keeps_the_name_the_editor_gave_it :: proc(t: ^testing.T) {
	if testkit.symbolic_links_unavailable() {
		return
	}
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("\n=== main.odin\npackage game\n=== player.odin\npackage on_disk\n")
	client := testkit.connect_in_process(t, files, test_options())
	directory := client.directory
	link := strings.concatenate({directory, "-link"})
	testing.expect(t, os.symlink(directory, link) == nil)
	defer {
		client.directory = directory
		_ = os.remove(link)
		testkit.disconnect(client)
	}
	client.directory = link
	testkit.initialize(client, test_options())

	testkit.open_document(client, "main.odin", "package unsaved\n")
	uris, _ := testkit.request_result(client, "test/packageUris", document_params(client, "main.odin"), []string)
	expected := []string{testkit.uri_in(client, "main.odin"), testkit.uri_in(client, "player.odin")}
	testing.expectf(t, slice.equal(uris, expected), "expected %q, got %q", expected, uris)

	content, _ := testkit.request_result(client, "test/readPath", Path_Params{testkit.path_in(directory, "main.odin")}, string)
	testing.expect_value(t, content, "package unsaved\n")
}

@(test)
files_are_named_after_the_folders_that_are_open_now :: proc(t: ^testing.T) {
	if testkit.symbolic_links_unavailable() {
		return
	}
	context.allocator = context.temp_allocator
	client := connect(t, "\n=== real/main.odin\npackage game\n=== real/player.odin\npackage game\n", test_options())
	defer testkit.disconnect(client)
	testing.expect(t, os.symlink(testkit.path_in(client.directory, "real"), testkit.path_in(client.directory, "link")) == nil)
	real := []string{testkit.uri_in(client, "real/main.odin"), testkit.uri_in(client, "real/player.odin")}
	linked := []string{testkit.uri_in(client, "link/main.odin"), testkit.uri_in(client, "link/player.odin")}

	for _ in 0 ..< 20 {
		expect_package_uris(client, real)
		for _ in 0 ..< 5 {
			testkit.send_request(client, "test/packageUris", document_params(client, "real/main.odin"))
		}
		testkit.change_folders(client, added = {"link"})
		expect_package_uris(client, linked)
		for _ in 0 ..< 5 {
			testkit.send_request(client, "test/packageUris", document_params(client, "real/main.odin"))
		}
		testkit.change_folders(client, removed = {"link"})
	}
}

@(private = "file")
expect_package_uris :: proc(client: ^testkit.Client, expected: []string, loc := #caller_location) {
	uris, _ := testkit.request_result(client, "test/packageUris", document_params(client, "real/main.odin"), []string, loc)
	testing.expectf(client.t, slice.equal(uris, expected), "expected %q, got %q", expected, uris, loc = loc)
}

@(test)
one_file_open_under_two_names_keeps_the_text_of_both :: proc(t: ^testing.T) {
	if testkit.symbolic_links_unavailable() {
		return
	}
	context.allocator = context.temp_allocator
	client := connect(t, "\n=== game/main.odin\npackage on_disk\n", test_options())
	defer testkit.disconnect(client)
	link := testkit.path_in(client.directory, "link")
	testing.expect(t, os.symlink(testkit.path_in(client.directory, "game"), link) == nil)

	testkit.open_document(client, "game/main.odin", "package first\n")
	testkit.open_document(client, "link/main.odin", "package second, longer\n")
	expect_document(client, "game/main.odin", "package second, longer\n")
	expect_document(client, "link/main.odin", "package second, longer\n")

	testkit.change_document(client, "game/main.odin", "package first!\n")
	expect_document(client, "game/main.odin", "package first!\n")
	testkit.close_document(client, "link/main.odin")
	expect_document(client, "game/main.odin", "package first!\n")

	testkit.open_document(client, "link/main.odin", "package third\n")
	testkit.close_document(client, "link/main.odin")
	expect_document(client, "game/main.odin", "package first!\n")
	testkit.close_document(client, "game/main.odin")
	expect_document(client, "game/main.odin", "package on_disk\n")
}

@(test)
a_request_sees_one_version_of_a_file :: proc(t: ^testing.T) {
	client := connect(t, "\n=== main.odin\npackage game\n=== player.odin\npackage first\n", test_options())
	defer testkit.disconnect(client)
	params := Path_Params{testkit.path_in(client.directory, "player.odin", context.temp_allocator)}
	texts, _ := testkit.request_result(client, "test/readWhileItChanges", params, []string)
	testing.expectf(t, slice.equal(texts, []string{"package first\n", "package first\n", "package first\n"}), "got %q", texts)
	later, _ := testkit.request_result(client, "test/readPath", params, string)
	testing.expect_value(t, later, "package changed\n")
}

@(test)
nothing_is_accepted_before_the_server_is_initialized :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("package on_disk\n")
	client := testkit.connect_in_process(t, files, test_options())
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package too_early\n")
	testkit.initialize(client, test_options())
	expect_document(client, "main.odin", "package on_disk\n")
}

@(test)
a_cancelled_result_is_not_written :: proc(t: ^testing.T) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	answer_too_late :: proc(ctx: ^request.Context, params: struct {}) -> string {
		cancellation.cancel(&ctx.cancellation)
		return "nobody waits for this"
	}
	method := request.method("test/late", answer_too_late)
	ctx: request.Context
	testing.expect_value(t, method.run(&ctx, i64(1), ""), "")
}

@(test)
a_request_keeps_its_file_while_others_are_released :: proc(t: ^testing.T) {
	client := connect(t, "\n=== main.odin\npackage game\n=== other.odin\npackage other\n=== third.odin\npackage third\n", test_options())
	defer testkit.disconnect(client)
	content, _ := testkit.request_result(client, "test/readAfterTrimming", document_params(client, "main.odin"), string)
	testing.expect_value(t, content, "package game\n")
}
