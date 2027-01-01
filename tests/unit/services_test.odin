package unit_tests

import "../../src/cancellation"
import "../../src/features"
import "../../src/index"
import "../../src/lsp"
import "../../src/request"
import "../../src/service"
import "../../src/services/indexing"
import "../../src/snapshot"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"

tell :: proc(host: ^service.Host, event, detail: string) {
	service.notify(host, "test/event", strings.concatenate({event, " ", detail}, context.temp_allocator))
}

expect_event :: proc(client: ^testkit.Client, expected: string, loc := #caller_location) {
	for {
		event, arrived := testkit.wait_for_call(client, .Notification, "test/event")
		if !testing.expectf(client.t, arrived, "%q did not happen", expected, loc = loc) {
			return
		}
		text: string
		lsp.decode(event.params, &text, client.allocator)
		if text == expected {
			return
		}
	}
}

@(private = "file")
reporter := service.Service {
	name = "reporter",
	start = proc(host: ^service.Host) -> rawptr {
		return host
	},
	settings_changed = proc(data: rawptr, owner: ^service.Owner, settings: ^workspace.Settings) {
		tell((^service.Host)(data), "settings", settings.target.name)
	},
	document_changed = proc(data: rawptr, owner: ^service.Owner, file: ^syntax.File) {
		tell((^service.Host)(data), "changed", file.text)
	},
	document_saved = proc(data: rawptr, owner: ^service.Owner, file: ^syntax.File) {
		tell((^service.Host)(data), "saved", file.text)
	},
	files_changed = proc(data: rawptr, owner: ^service.Owner, paths: []string) {
		for path in paths {
			tell((^service.Host)(data), "file", os.base(path))
		}
	},
	stop = proc(data: rawptr) {},
}

service_options :: proc(tested: []service.Service, features: []request.Feature = nil) -> testkit.Options {
	options := testkit.default_options()
	options.services = tested
	options.odin_root = testkit.fixture_root(context.temp_allocator)
	options.features = features
	return options
}

@(test)
services_hear_about_settings_documents_and_files :: proc(t: ^testing.T) {
	options := service_options({reporter})
	options.odin_root = ""
	client := connect(t, "\n=== ravenls.json5\n{\"target\": \"linux_amd64\"}\n=== main.odin\npackage game\n", options)
	defer testkit.disconnect(client)
	expect_event(client, "settings linux_amd64")
	testkit.change_on_disk(client, "ravenls.json5", `{"target": "windows_amd64"}`)
	expect_event(client, "settings windows_amd64")

	testkit.open_document(client, "main.odin", "package game\n")
	expect_event(client, "changed package game\n")
	testkit.change_document(client, "main.odin", "package games\n")
	expect_event(client, "changed package games\n")
	testkit.save_document(client, "main.odin")
	expect_event(client, "saved package games\n")
	testkit.close_document(client, "main.odin")
	expect_event(client, "file main.odin")
	testkit.change_on_disk(client, "player.odin", "package game\n")
	expect_event(client, "file player.odin")
}

@(private = "file")
Watched_File :: struct {
	host: ^service.Host,
	file: ^syntax.File,
}

@(private = "file")
forget_watched_file :: proc(watched: ^Watched_File) {
	syntax.release(watched.file)
	free(watched, watched.host.allocator)
}

@(private = "file")
parse_watcher := service.Service {
	name = "parse watcher",
	start = proc(host: ^service.Host) -> rawptr {
		return host
	},
	document_changed = proc(data: rawptr, owner: ^service.Owner, file: ^syntax.File) {
		host := (^service.Host)(data)
		watched := new(Watched_File, host.allocator)
		watched^ = {host, syntax.retain(file)}
		service.submit(host, proc(watched: ^Watched_File, stop: ^cancellation.Token) {
			for !syntax.is_parsed(watched.file) && !cancellation.is_cancelled(stop) {
				thread.yield()
			}
			if syntax.is_parsed(watched.file) {
				tell(watched.host, "parsed", watched.file.text)
			}
			forget_watched_file(watched)
		}, watched, forget_watched_file)
	},
	stop = proc(data: rawptr) {},
}

@(test)
every_version_is_parsed_before_anyone_asks :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", service_options({parse_watcher}))
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package game\n")
	expect_event(client, "parsed package game\n")
	testkit.change_document(client, "main.odin", "package games\n")
	expect_event(client, "parsed package games\n")
}

@(private = "file")
Endless_Work :: struct {
	host: ^service.Host,
}

@(private = "file")
forget_work :: proc(work: ^Endless_Work) {
	free(work, work.host.allocator)
}

@(private = "file")
busy := service.Service {
	name = "busy",
	start = proc(host: ^service.Host) -> rawptr {
		for _ in 0 ..< 5 {
			work := new(Endless_Work, host.allocator)
			work.host = host
			service.submit(host, proc(work: ^Endless_Work, stop: ^cancellation.Token) {
				tell(work.host, "working", "")
				for !cancellation.is_cancelled(stop) {
					thread.yield()
				}
				service.post_to_owner(work.host, proc(work: ^Endless_Work, owner: ^service.Owner) {
					forget_work(work)
				}, work, forget_work)
			}, work, forget_work)
		}
		return nil
	},
	stop = proc(data: rawptr) {},
}

@(private = "file")
read_text :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> string {
	return ctx.file.text
}

@(private = "file")
READERS := []request.Method{request.method("test/readText", read_text)}

@(test)
endless_background_work_neither_blocks_requests_nor_outlives_the_server :: proc(t: ^testing.T) {
	tracker: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracker, runtime.heap_allocator(), runtime.heap_allocator())
	defer mem.tracking_allocator_destroy(&tracker)
	options := service_options({busy}, {{methods = READERS}})
	options.allocator = mem.tracking_allocator(&tracker)

	client := connect(t, "package game\n", options)
	expect_event(client, "working ")
	content, _ := testkit.request_result(client, "test/readText", document_params(client, "main.odin"), string)
	testing.expect_value(t, content, "package game\n")
	testkit.disconnect(client)
	testing.expect_value(t, len(tracker.allocation_map), 0)
	testing.expect_value(t, len(tracker.bad_free_array), 0)
}

@(private = "file")
Kept_View :: struct {
	host:  ^service.Host,
	view:  ^snapshot.View,
	files: snapshot.Request_Files,
}

@(private = "file")
view_keeper := service.Service {
	name = "view keeper",
	start = proc(host: ^service.Host) -> rawptr {
		kept := new(Kept_View, host.allocator)
		kept.host = host
		return kept
	},
	document_changed = proc(data: rawptr, owner: ^service.Owner, file: ^syntax.File) {
		kept := (^Kept_View)(data)
		view := service.current_view(owner)
		if kept.view == nil && view.index != nil {
			kept.view = snapshot.retain(view)
			kept.files = snapshot.begin_files(view, kept.host.allocator)
			player, _ := os.join_path({view.settings.roots[0], "player.odin"}, context.temp_allocator)
			assert(snapshot.hold_file(&kept.files, player) != nil)
			tell(kept.host, "kept", "")
		}
	},
	stop = proc(data: rawptr) {
		kept := (^Kept_View)(data)
		if kept.view != nil {
			assert(len(index.packages(kept.view.index, "", context.temp_allocator)) > 0)
			snapshot.end_files(&kept.files)
			snapshot.release(kept.view)
		}
		free(kept, kept.host.allocator)
	},
}

@(test)
a_service_may_keep_a_view_until_it_stops :: proc(t: ^testing.T) {
	client := connect(t, "\n=== main.odin\npackage game\n=== player.odin\npackage game\n", service_options({indexing.SERVICE, view_keeper}, {{methods = INDEX_READERS}}))
	defer testkit.disconnect(client)
	expect_indexed(client, "game")
	testkit.open_document(client, "main.odin", "package game\n")
	expect_event(client, "kept ")
}

@(private = "file")
Reposted_Work :: struct {
	host:  ^service.Host,
	posts: int,
}

@(private = "file")
post_again :: proc(work: ^Reposted_Work) {
	work.posts += 1
	if work.posts < 3 {
		service.post_to_owner(work.host, proc(work: ^Reposted_Work, owner: ^service.Owner) {}, work, post_again)
	} else {
		tell(work.host, "discarded", "")
		free(work, work.host.allocator)
	}
}

@(private = "file")
reposter := service.Service {
	name = "reposter",
	start = proc(host: ^service.Host) -> rawptr {
		work := new(Reposted_Work, host.allocator)
		work.host = host
		service.submit(host, proc(work: ^Reposted_Work, stop: ^cancellation.Token) {
			for !cancellation.is_cancelled(stop) {
				thread.yield()
			}
			post_again(work)
		}, work, post_again)
		return nil
	},
	stop = proc(data: rawptr) {},
}

@(test)
discarded_work_may_post_again_without_blocking_the_shutdown :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", service_options({reposter}))
	testkit.notify(client, "exit", nil)
	expect_event(client, "discarded ")
	testkit.disconnect(client)
}

@(private = "file")
late_worker := service.Service {
	name = "late worker",
	start = proc(host: ^service.Host) -> rawptr {
		return host
	},
	stop = proc(data: rawptr) {
		host := (^service.Host)(data)
		for event in ([]string{"submitted", "posted"}) {
			work := new(Late_Work, host.allocator)
			work^ = {host, event}
			if event == "submitted" {
				service.submit(host, proc(work: ^Late_Work, stop: ^cancellation.Token) {}, work, tell_discarded)
			} else {
				service.post_to_owner(host, proc(work: ^Late_Work, owner: ^service.Owner) {}, work, tell_discarded)
			}
		}
	},
}

@(private = "file")
Late_Work :: struct {
	host:  ^service.Host,
	event: string,
}

@(private = "file")
tell_discarded :: proc(work: ^Late_Work) {
	tell(work.host, "discarded", work.event)
	free(work, work.host.allocator)
}

@(test)
work_started_while_a_service_stops_is_discarded :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", service_options({late_worker}))
	defer testkit.disconnect(client)
	testkit.notify(client, "exit", nil)
	expect_event(client, "discarded submitted")
	expect_event(client, "discarded posted")
}

@(private = "file")
wasteful := service.Service {
	name = "wasteful",
	start = proc(host: ^service.Host) -> rawptr {
		return host
	},
	files_changed = proc(data: rawptr, owner: ^service.Owner, paths: []string) {
		in_use := temporary_memory_in_use()
		_ = make([]byte, 1 << 20, context.temp_allocator)
		tell((^service.Host)(data), os.base(paths[0]), "clean" if in_use < 1 << 20 else "wasted")
	},
	stop = proc(data: rawptr) {},
}

@(test)
the_state_owner_gives_back_temporary_memory :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", service_options({wasteful}))
	defer testkit.disconnect(client)
	for name in ([]string{"a.odin", "b.odin", "c.odin"}) {
		testkit.change_on_disk(client, name, "package game\n")
		expect_event(client, strings.concatenate({name, " clean"}, context.temp_allocator))
	}
}

@(private = "file")
Blocked_Owner :: struct {
	host:          ^service.Host,
	entered, open: sync.Sema,
}

@(private = "file")
blocked_owner: Blocked_Owner

@(private = "file")
owner_blocker := service.Service {
	name = "owner blocker",
	start = proc(host: ^service.Host) -> rawptr {
		blocked_owner.host = host
		return nil
	},
	files_changed = proc(data: rawptr, owner: ^service.Owner, paths: []string) {
		sync.post(&blocked_owner.entered)
		sync.wait(&blocked_owner.open)
	},
	stop = proc(data: rawptr) {},
}

@(test)
a_call_posted_right_behind_exit_is_discarded :: proc(t: ^testing.T) {
	client := connect(t, "package game\n", service_options({owner_blocker}))
	defer testkit.disconnect(client)
	testkit.change_on_disk(client, "main.odin", "package game\n")
	sync.wait(&blocked_owner.entered)
	testkit.notify(client, "exit", nil)
	host := blocked_owner.host
	work := new(Late_Work, host.allocator)
	work^ = {host, "behind exit"}
	service.post_to_owner(host, proc(work: ^Late_Work, owner: ^service.Owner) {}, work, tell_discarded)
	sync.post(&blocked_owner.open)
	expect_event(client, "discarded behind exit")
}

@(test)
services_only_hear_about_folders_and_code_on_disk :: proc(t: ^testing.T) {
	client := connect(t, "\n=== main.odin\npackage game\n=== art/notes.txt\nnothing\n=== .git/refs/head\nnothing\n", service_options({reporter}))
	defer testkit.disconnect(client)
	paths := []string{"art/notes.txt", ".git/refs", ".git/gone", "art", "gone"}
	events := make([]lsp.File_Event, len(paths), context.temp_allocator)
	for path, i in paths {
		events[i] = {testkit.uri_in(client, path), .Deleted if strings.has_suffix(path, "gone") else .Created}
	}
	testkit.notify(client, "workspace/didChangeWatchedFiles", lsp.Did_Change_Watched_Files_Params{events})
	for expected in ([]string{"file art", "file gone"}) {
		for {
			event, arrived := testkit.wait_for_call(client, .Notification, "test/event")
			text: string
			lsp.decode(event.params, &text, client.allocator)
			if !arrived || strings.has_prefix(text, "file ") {
				testing.expect_value(t, text, expected)
				break
			}
		}
	}
}

@(test)
deleted_files_that_are_no_code_never_reach_the_services :: proc(t: ^testing.T) {
	options := testkit.with_index(service_options(nil))
	options.services = {indexing.SERVICE, reporter}
	client := connect(t, "\n=== main.odin\npackage game\n=== gone/code.odin\npackage gone\n", options)
	defer testkit.disconnect(client)
	testkit.wait_for_index(client)
	testkit.remove_directory(testkit.path_in(client.directory, "gone", context.temp_allocator))
	events := make([dynamic]lsp.File_Event, context.temp_allocator)
	for i in 0 ..< 300 {
		append(&events, lsp.File_Event{testkit.uri_in(client, fmt.tprintf("build/object_%d.o", i)), .Deleted})
	}
	append(&events, lsp.File_Event{testkit.uri_in(client, "gone"), .Deleted})
	testkit.notify(client, "workspace/didChangeWatchedFiles", lsp.Did_Change_Watched_Files_Params{events[:]})
	for {
		event, arrived := testkit.wait_for_call(client, .Notification, "test/event")
		text: string
		lsp.decode(event.params, &text, client.allocator)
		if !arrived || strings.has_prefix(text, "file ") {
			testing.expect_value(t, text, "file code.odin")
			break
		}
	}
}

@(private = "file")
always_busy := service.Service {
	name = "always busy",
	start = proc(host: ^service.Host) -> rawptr {
		return nil
	},
	is_busy = proc(data: rawptr) -> bool {
		return true
	},
	stop = proc(data: rawptr) {},
}

@(test)
missing_paths_reach_the_services_while_one_of_them_is_busy :: proc(t: ^testing.T) {
	options := testkit.with_index(service_options(nil))
	options.services = {indexing.SERVICE, reporter, always_busy}
	client := connect(t, "package game\n", options)
	defer testkit.disconnect(client)
	testkit.wait_for_index(client)
	events := []lsp.File_Event{{testkit.uri_in(client, "never_indexed"), .Deleted}}
	testkit.notify(client, "workspace/didChangeWatchedFiles", lsp.Did_Change_Watched_Files_Params{events})
	expect_event(client, "file never_indexed")
}

@(private = "file")
stranger := service.Service {
	name = "stranger",
	start = proc(host: ^service.Host) -> rawptr {
		return host
	},
	settings_changed = proc(data: rawptr, owner: ^service.Owner, settings: ^workspace.Settings) {
		tell((^service.Host)(data), "stranger", settings.target.name)
	},
	stop = proc(data: rawptr) {},
}

@(private = "file")
stalling := service.Service {
	name = "stalling",
	start = proc(host: ^service.Host) -> rawptr {
		work := new(Endless_Work, host.allocator)
		work.host = host
		service.submit(host, proc(work: ^Endless_Work, stop: ^cancellation.Token) {
			tell(work.host, "working", "")
			for !cancellation.is_cancelled(stop) {
				thread.yield()
			}
			service.post_to_owner(work.host, proc(work: ^Endless_Work, owner: ^service.Owner) {
				forget_work(work)
			}, work, forget_work)
		}, work, forget_work)
		return nil
	},
	stop = proc(data: rawptr) {},
}

@(test)
a_reported_change_does_not_wait_for_a_pass_that_verifies_the_files :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := service_options({stalling}, {{methods = READERS}})
	client := connect(t, "package game\n", options)
	defer testkit.disconnect(client)
	expect_event(client, "working ")
	time.sleep(2100 * time.Millisecond)
	testkit.request_result(client, "test/readText", document_params(client, "main.odin"), string)

	testkit.change_on_disk(client, "main.odin", "package changed\n")
	content, _ := testkit.request_result(client, "test/readText", document_params(client, "main.odin"), string, timeout = 5 * time.Second)

	testing.expect_value(t, content, "package changed\n")
}

@(private = "file")
lagging := service.Service {
	name = "lagging",
	start = proc(host: ^service.Host) -> rawptr {
		return host
	},
	settings_changed = proc(data: rawptr, owner: ^service.Owner, settings: ^workspace.Settings) {
		service.publish_index(owner, index.create((^service.Host)(data).index_pool, nil, 0))
	},
	stop = proc(data: rawptr) {},
}

@(test)
a_request_waiting_for_the_index_can_be_cancelled_and_outlives_nothing :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nstart :: proc() {}\n"
	client := connect(t, code, service_options({lagging}, features.ALL))
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", code)
	document := lsp.Text_Document_Identifier{testkit.uri_in(client, "main.odin")}
	position := testkit.position_in(client, code, strings.index(code, "start"))
	rename := lsp.Rename_Params{document, position, "begin"}
	cancelled := testkit.send_request(client, "textDocument/rename", rename)
	references := testkit.send_request(client, "textDocument/references", lsp.Reference_Params{text_document = document, position = position})
	time.sleep(50 * time.Millisecond)

	testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{cancelled})
	testkit.notify(client, "$/cancelRequest", lsp.Cancel_Params{references})

	for id in ([]i64{cancelled, references}) {
		answer, answered := testkit.wait_for_answer(client, id)
		testing.expectf(t, answered && testkit.error_code_of(answer) == .Request_Cancelled, "answered %v with %s", answered, answer.error if answer.error != "" else answer.result)
	}
	testkit.send_request(client, "textDocument/rename", rename)
}

@(private = "file")
Following :: struct {
	host:     ^service.Host,
	settings: int,
}

@(private = "file")
following := service.Service {
	name = "following",
	start = proc(host: ^service.Host) -> rawptr {
		made := new(Following, host.allocator)
		made.host = host
		return made
	},
	settings_changed = proc(data: rawptr, owner: ^service.Owner, settings: ^workspace.Settings) {
		followed := (^Following)(data)
		followed.settings += 1
		if followed.settings == 1 {
			service.publish_index(owner, index.create(followed.host.index_pool, nil, 0))
		}
	},
	disk_advanced = proc(data: rawptr, owner: ^service.Owner) {
		followed := (^Following)(data)
		if followed.settings > 1 {
			service.publish_index(owner, index.create(followed.host.index_pool, nil, service.current_view(owner).root.revision))
		}
	},
	stop = proc(data: rawptr) {
		followed := (^Following)(data)
		free(followed, followed.host.allocator)
	},
}

@(test)
a_request_waiting_for_the_index_is_answered_after_the_folders_change :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nstart :: proc() {}\n"
	client := connect(t, "\n=== main.odin\npackage game\n\nstart :: proc() {}\n=== extra/e.odin\npackage extra\n", service_options({following}, features.ALL))
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", code)
	for i in 0 ..< 5 {
		testkit.change_on_disk(client, "bump.odin", fmt.tprintf("package game\n\nbump_%d :: %d\n", i, i))
	}
	references := testkit.send_request(client, "textDocument/references", lsp.Reference_Params{text_document = {testkit.uri_in(client, "main.odin")}, position = testkit.position_in(client, code, strings.index(code, "start"))})
	time.sleep(100 * time.Millisecond)

	testkit.change_folders(client, {"extra"})

	answer, answered := testkit.wait_for_answer(client, references, 5 * time.Second)
	testing.expectf(t, answered && answer.error == "", "answered %v with %s", answered, answer.error)
}

@(private = "file")
Announcer :: struct {
	host:    ^service.Host,
	changed: ^sync.Sema,
}

@(private = "file")
announced: sync.Sema

@(private = "file")
announcing := service.Service {
	name = "announcing",
	start = proc(host: ^service.Host) -> rawptr {
		return host
	},
	document_changed = proc(data: rawptr, owner: ^service.Owner, file: ^syntax.File) {
		host := (^service.Host)(data)
		service.notify(host, "textDocument/publishDiagnostics", lsp.Publish_Diagnostics_Params{uri = file.uri, diagnostics = {{message = file.text}}})
		sync.post(&announced)
	},
	stop = proc(data: rawptr) {},
}

@(test)
a_client_that_does_not_read_delays_nothing_and_gets_only_the_newest_diagnostics :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := connect(t, "\n=== main.odin\npackage game\n", service_options({announcing}))
	defer testkit.disconnect(client)
	sync.lock(&client.mutex)
	_ = testkit.send_request(client, "test/noSuchMethod", struct {}{})

	testkit.open_document(client, "main.odin", "package game\n")
	is_first_told := sync.sema_wait_with_timeout(&announced, 5 * time.Second)
	testkit.change_document(client, "main.odin", "package game\n// second\n")
	is_second_told := sync.sema_wait_with_timeout(&announced, 5 * time.Second)
	testkit.change_document(client, "main.odin", "package game\n// third\n")
	is_third_told := sync.sema_wait_with_timeout(&announced, 5 * time.Second)
	sync.unlock(&client.mutex)

	if !testing.expect(t, is_first_told && is_second_told && is_third_told, "the server waited for the client") {
		return
	}
	first, received := testkit.wait_for_call(client, .Notification, "textDocument/publishDiagnostics")
	testing.expect(t, received)
	testing.expectf(t, strings.contains(first.params, "third"), "received %s", first.params)
	_, is_more := testkit.wait_for_call(client, .Notification, "textDocument/publishDiagnostics", 100 * time.Millisecond)
	testing.expect(t, !is_more, "an older version of the diagnostics was sent as well")
}

@(private = "file")
Stalled_Owner :: struct {
	entered, release: sync.Sema,
}

@(private = "file")
stalled: Stalled_Owner

@(private = "file")
owner_stalling := service.Service {
	name = "owner stalling",
	start = proc(host: ^service.Host) -> rawptr {
		return host
	},
	document_changed = proc(data: rawptr, owner: ^service.Owner, file: ^syntax.File) {
		sync.post(&stalled.entered)
		sync.wait(&stalled.release)
	},
	stop = proc(data: rawptr) {},
}

@(private = "file")
Flood :: struct {
	client: ^testkit.Client,
	body:   string,
	sent:   sync.Sema,
}

@(test)
reading_waits_while_the_owner_is_far_behind :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := connect(t, "\n=== main.odin\npackage game\n", service_options({owner_stalling}))
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package game\n")
	sync.wait(&stalled.entered)

	flood := Flood{client = client, body = lsp.encode_notification("test/noise", struct{ text: string }{strings.repeat("x", 1 << 20)})}
	sender := thread.create_and_start_with_data(&flood, proc(data: rawptr) {
		flood := (^Flood)(data)
		for _ in 0 ..< 70 {
			testkit.send_raw(flood.client, flood.body)
		}
		sync.post(&flood.sent)
	})
	defer thread.destroy(sender)

	is_taken_at_once := sync.sema_wait_with_timeout(&flood.sent, 500 * time.Millisecond)
	sync.post(&stalled.release)
	testing.expect(t, !is_taken_at_once, "70 MiB were taken in while the owner was busy")
	if !is_taken_at_once {
		testing.expect(t, sync.sema_wait_with_timeout(&flood.sent, 10 * time.Second), "reading never went on")
	}
	thread.join(sender)
}

@(test)
reading_never_waits_for_an_owner_that_has_left :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := connect(t, "\n=== main.odin\npackage game\n", testkit.default_options())
	defer testkit.disconnect(client)
	testkit.notify(client, "exit", struct {}{})
	time.sleep(100 * time.Millisecond)

	flood := Flood{client = client, body = lsp.encode_notification("test/noise", struct{ text: string }{strings.repeat("x", 1 << 20)})}
	sender := thread.create_and_start_with_data(&flood, proc(data: rawptr) {
		flood := (^Flood)(data)
		for _ in 0 ..< 70 {
			testkit.send_raw(flood.client, flood.body)
		}
		sync.post(&flood.sent)
	})

	is_sent := sync.sema_wait_with_timeout(&flood.sent, 10 * time.Second)
	testing.expect(t, is_sent, "reading waited for an owner that had left")
	if is_sent {
		thread.join(sender)
		thread.destroy(sender)
	}
}
