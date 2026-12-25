package unit_tests

import "../../src/cancellation"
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
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"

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
	file_changed = proc(data: rawptr, owner: ^service.Owner, path: string) {
		tell((^service.Host)(data), "file", os.base(path))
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
	client := connect(t, "\n=== ravenls.json\n{\"target\": \"linux_amd64\"}\n=== main.odin\npackage game\n", options)
	defer testkit.disconnect(client)
	expect_event(client, "settings linux_amd64")
	testkit.change_on_disk(client, "ravenls.json", `{"target": "windows_amd64"}`)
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

@(test)
notifications_carry_any_parameters :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	testing.expect_value(t, lsp.encode_notification("test/event", fmt.tprint("a")), `{"jsonrpc":"2.0","method":"test/event","params":"a"}`)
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

when .Thread not_in ODIN_SANITIZER_FLAGS {
	@(test)
	work_without_a_discard_is_refused :: proc(t: ^testing.T) {
		testing.expect_assert(t, "background work needs a discard procedure")
		host: service.Host
		service.submit(&host, proc(data: ^int, stop: ^cancellation.Token) {}, nil, nil)
	}

	@(test)
	a_posted_call_without_a_discard_is_refused :: proc(t: ^testing.T) {
		testing.expect_assert(t, "a posted call needs a discard procedure")
		host: service.Host
		service.post_to_owner(&host, proc(data: ^int, owner: ^service.Owner) {}, nil, nil)
	}
}

@(test)
tests_start_no_service_that_they_did_not_name :: proc(t: ^testing.T) {
	testing.expect_value(t, len(testkit.default_options().services), 0)
}

@(private = "file")
wasteful := service.Service {
	name = "wasteful",
	start = proc(host: ^service.Host) -> rawptr {
		return host
	},
	file_changed = proc(data: rawptr, owner: ^service.Owner, path: string) {
		in_use := temporary_memory_in_use()
		_ = make([]byte, 1 << 20, context.temp_allocator)
		tell((^service.Host)(data), os.base(path), "clean" if in_use < 1 << 20 else "wasted")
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
	file_changed = proc(data: rawptr, owner: ^service.Owner, path: string) {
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

@(test)
the_server_keeps_its_own_copy_of_every_list_in_its_options :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	complete :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
		return {}
	}
	offer :: proc(ctx: ^request.Context, params: lsp.Code_Action_Params) -> []lsp.Code_Action {
		return nil
	}
	services := []service.Service{reporter}
	methods := []request.Method{READERS[0]}
	triggers := []string{"."}
	kinds := []string{lsp.QUICK_FIX}
	features := []request.Feature{{methods = methods, completion = {complete = complete, trigger_characters = triggers}, code_actions = {offer = offer, kinds = kinds}}}
	options := service_options(services, features)
	files, _ := testkit.parse_project("package game\n")
	client := testkit.connect_in_process(t, files, options)
	defer testkit.disconnect(client)

	services[0] = stranger
	features[0] = {}
	methods[0] = {}
	triggers[0] = "!"
	kinds[0] = lsp.REFACTOR_REWRITE

	testkit.initialize(client, options)
	event, _ := testkit.wait_for_call(client, .Notification, "test/event")
	testing.expectf(t, !strings.contains(event.params, "stranger"), "a list that changed after the start decides which service runs: %s", event.params)
	completion, _ := client.capabilities.completion_provider.?
	testing.expectf(t, slice.equal(completion.trigger_characters, []string{"."}), "got %q", completion.trigger_characters)
	code_action, _ := client.capabilities.code_action_provider.?
	testing.expectf(t, slice.equal(code_action.code_action_kinds, []string{lsp.QUICK_FIX}), "got %q", code_action.code_action_kinds)
	answer, answered := testkit.wait_for_answer(client, testkit.send_request(client, READERS[0].name, struct {}{}))
	testing.expect(t, answered && testkit.error_code_of(answer) != .Method_Not_Found)
}
