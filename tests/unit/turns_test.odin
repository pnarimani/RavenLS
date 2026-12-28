package unit_tests

import "../../src/files"
import "../../src/lsp"
import "../../src/machine"
import "../../src/request"
import "../testkit"
import "core:fmt"
import "core:strings"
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
Kept_Turn :: struct {
	entered, release: sync.Sema,
}

@(private = "file")
kept: Kept_Turn

@(private = "file")
keep_the_turn :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	if !request.take_turn(ctx) {
		return ""
	}
	sync.post(&kept.entered)
	sync.wait(&kept.release)
	return ctx.file.text
}

@(private = "file")
large_runs: int

@(private = "file")
count_large_runs :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> int {
	sync.atomic_add(&large_runs, 1)
	return sync.atomic_load(&large_runs) if request.take_turn(ctx) else 0
}

@(test)
a_method_known_to_be_large_runs_only_once :: proc(t: ^testing.T) {
	options := testkit.default_options()
	options.features = {{methods = []request.Method{request.method("test/countLargeRuns", count_large_runs, speed = .Large)}}}
	options.worker_count = 4
	client := connect(t, "package game\n", options)
	defer testkit.disconnect(client)
	runs, _ := testkit.request_result(client, "test/countLargeRuns", document_params(client, "main.odin"), int, #location())
	testing.expect_value(t, runs, 1)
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
	if files.budget_of(ctx.view.root.store) != machine.limits_for(0, .Unknown).files_in_search {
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
	request.method("test/keepTheTurn", keep_the_turn),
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

@(private = "file")
rename_request :: proc(client: ^testkit.Client, code, before, new_name: string) -> i64 {
	params := lsp.Rename_Params {
		text_document = {testkit.uri_in(client, "main.odin")},
		position      = testkit.position_in(client, code, strings.index(code, before) + len(before)),
		new_name      = new_name,
	}
	return testkit.send_request(client, "textDocument/rename", params)
}

@(test)
renaming_a_parameter_that_few_files_mention_does_not_wait_for_a_large_search :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	CODE :: "package game\n\nwalk :: proc(step: int) {}\nrun :: proc(distance: int) {}\n\nmain :: proc() {\n\twalk(step = 1)\n\trun(distance = 1)\n}\n"
	source := strings.builder_make()
	strings.write_string(&source, "\n=== main.odin\n" + CODE)
	for i in 0 ..< 20 {
		fmt.sbprintf(&source, "=== other_%d.odin\npackage game\n\nuse_%d :: proc() {{\n\tdistance := %d\n\t_ = distance\n}}\n", i, i, i)
	}
	files, problem := testkit.parse_project(strings.to_string(source))
	testing.expect_value(t, problem, "")
	options := testkit.with_index(testkit.default_options(), FEATURES)
	options.odin_root = testkit.fixture_root()
	client := testkit.connect_in_process(t, files, options)
	defer testkit.disconnect(client)
	testkit.initialize(client, options)
	testkit.wait_for_index(client)
	document := document_params(client, "main.odin")

	holder := testkit.send_request(client, "test/keepTheTurn", document)
	sync.wait(&kept.entered)
	expect_text(client, rename_request(client, CODE, "walk :: proc(", "length"))
	many_old := rename_request(client, CODE, "run :: proc(", "span")
	many_new := rename_request(client, CODE, "walk :: proc(", "distance")
	expect_text(client, testkit.send_request(client, "test/searchOneFile", document))
	testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{many_old})
	testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{many_new})
	expect_error(client, many_old, .Request_Cancelled)
	expect_error(client, many_new, .Request_Cancelled)
	sync.post(&kept.release)
	expect_text(client, holder)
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

@(private = "file")
Held_Search :: struct {
	entered, open: sync.Sema,
}

@(private = "file")
held: Held_Search

@(private = "file")
hold_the_search :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	if !request.take_turn(ctx) {
		return ""
	}
	sync.post(&held.entered)
	sync.wait(&held.open)
	return ctx.file.text
}

@(private = "file")
decorate :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	if !request.take_turn(ctx, .Decoration) {
		return ""
	}
	return ctx.file.text
}

@(test)
decorations_do_not_wait_behind_a_large_search :: proc(t: ^testing.T) {
	methods := []request.Method{request.method("test/decorate", decorate), request.method("test/holdTheSearch", hold_the_search)}
	options := testkit.default_options()
	options.features = []request.Feature{{methods = methods}}
	options.worker_count = 2
	client := connect(t, "package game\n", options)
	defer testkit.disconnect(client)
	document := document_params(client, "main.odin")
	search := testkit.send_request(client, "test/holdTheSearch", document)
	sync.wait(&held.entered)
	expect_text(client, testkit.send_request(client, "test/decorate", document))
	sync.post(&held.open)
	expect_text(client, search)
}

@(private = "file")
latest: Waiting_Line

@(private = "file")
hold_for_the_latest :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	sync.post(&latest.holding)
	sync.wait(&latest.release)
	return ctx.file.text
}

@(private = "file")
echo_text :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	return ctx.file.text
}

@(test)
a_newer_request_replaces_one_that_has_not_started :: proc(t: ^testing.T) {
	methods := []request.Method {
		request.method("test/holdAWorker", hold_for_the_latest),
		request.method("test/latestWins", echo_text, replaces = true),
		request.method("test/everyOne", echo_text),
	}
	options := testkit.default_options()
	options.features = []request.Feature{{methods = methods}}
	options.worker_count = 2
	client := connect(t, "\n=== main.odin\npackage game\n=== other.odin\npackage game\n", options)
	defer testkit.disconnect(client)
	document := document_params(client, "main.odin")
	held: [2]i64
	for &id in held {
		id = testkit.send_request(client, "test/holdAWorker", document)
		sync.wait(&latest.holding)
	}

	older := testkit.send_request(client, "test/latestWins", document)
	kept := testkit.send_request(client, "test/everyOne", document)
	elsewhere := testkit.send_request(client, "test/latestWins", document_params(client, "other.odin"))
	newer := testkit.send_request(client, "test/latestWins", document)
	expect_error(client, older, .Request_Cancelled)

	sync.post(&latest.release, len(held))
	for id in held {
		expect_text(client, id)
	}
	expect_text(client, kept)
	expect_text(client, elsewhere)
	expect_text(client, newer)
}

@(private = "file")
decorating: Waiting_Line

@(private = "file")
hold_a_decoration :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	if !request.take_turn(ctx, .Decoration) {
		return ""
	}
	sync.post(&decorating.holding)
	sync.wait(&decorating.release)
	return ctx.file.text
}

@(test)
decorating_one_document_does_not_wait_for_another :: proc(t: ^testing.T) {
	methods := []request.Method{request.method("test/decorate", decorate), request.method("test/holdADecoration", hold_a_decoration)}
	options := testkit.default_options()
	options.features = []request.Feature{{methods = methods}}
	options.worker_count = 2
	client := connect(t, "\n=== main.odin\npackage game\n=== other.odin\npackage game\n", options)
	defer testkit.disconnect(client)
	held := testkit.send_request(client, "test/holdADecoration", document_params(client, "main.odin"))
	sync.wait(&decorating.holding)
	other := testkit.send_request(client, "test/decorate", document_params(client, "other.odin"))
	same := testkit.send_request(client, "test/decorate", document_params(client, "main.odin"))
	expect_text(client, other)
	_, is_early := testkit.wait_for_answer(client, same, 100 * time.Millisecond)
	testing.expect(t, !is_early, "two requests decorated one document at once")

	sync.post(&decorating.release)
	expect_text(client, held)
	expect_text(client, same)
}

@(private = "file")
ranged: Waiting_Line

@(private = "file")
hold_for_a_range :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	sync.post(&ranged.holding)
	sync.wait(&ranged.release)
	return ctx.file.text
}

@(private = "file")
answer_range :: proc(ctx: ^request.Context, params: lsp.Inlay_Hint_Params) -> string {
	return ctx.file.text
}

@(test)
a_request_for_another_range_replaces_nothing :: proc(t: ^testing.T) {
	methods := []request.Method{request.method("test/holdAWorker", hold_for_a_range), request.method("test/range", answer_range, replaces = true)}
	options := testkit.default_options()
	options.features = []request.Feature{{methods = methods}}
	options.worker_count = 2
	client := connect(t, "package game\n", options)
	defer testkit.disconnect(client)
	document := document_params(client, "main.odin")
	held: [2]i64
	for &id in held {
		id = testkit.send_request(client, "test/holdAWorker", document)
		sync.wait(&ranged.holding)
	}
	first := lsp.Inlay_Hint_Params{document.text_document, {{0, 0}, {10, 0}}}
	second := lsp.Inlay_Hint_Params{document.text_document, {{20, 0}, {30, 0}}}

	above := testkit.send_request(client, "test/range", first)
	below := testkit.send_request(client, "test/range", second)
	again := testkit.send_request(client, "test/range", second)
	expect_error(client, below, .Request_Cancelled)

	sync.post(&ranged.release, len(held))
	for id in held {
		expect_text(client, id)
	}
	expect_text(client, above)
	expect_text(client, again)
}

@(test)
replacing_requests_that_are_just_finishing_is_safe :: proc(t: ^testing.T) {
	methods := []request.Method{request.method("test/latestWins", echo_text, replaces = true)}
	options := testkit.default_options()
	options.features = []request.Feature{{methods = methods}}
	options.worker_count = 4
	client := connect(t, "package game\n", options)
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package game\n")
	document := document_params(client, "main.odin")
	last: i64
	for _ in 0 ..< 8000 {
		last = testkit.send_request(client, "test/latestWins", document)
	}
	expect_text(client, last)
}
