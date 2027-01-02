package unit_tests

import "../../src/files"
import "../../src/arenas"
import "../../src/cancellation"
import "../../src/index"
import "../../src/lsp"
import "../../src/request"
import "../../src/service"
import "../../src/services/indexing"
import "../../src/snapshot"
import "../../src/syntax"
import "../../src/threads"
import "../../src/workspace"
import "../testkit"
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"

names_in_index :: proc(ctx: ^request.Context, params: struct {}) -> []string {
	if ctx.view.index == nil {
		return nil
	}
	names := make([dynamic]string)
	for pkg in index.packages(ctx.view.index, "") {
		append(&names, pkg.import_path if pkg.import_path != "" else pkg.name)
	}
	for found in index.exported(ctx.view.index, {is_prefix = true}) {
		append(&names, found.name if found.pkg.import_path == "" else strings.concatenate({found.pkg.import_path, ".", found.name}))
	}
	return names[:]
}

INDEX_READERS := []request.Method{request.method("test/namesInIndex", names_in_index)}

wait_for_names :: proc(client: ^testkit.Client, name: string, should_exist: bool, loc := #caller_location) {
	started := time.tick_now()
	for time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		names, _ := testkit.request_result(client, "test/namesInIndex", struct {}{}, []string, loc)
		if slice.contains(names, name) == should_exist {
			return
		}
		time.sleep(time.Millisecond)
	}
	testing.expectf(client.t, false, "%s %s", name, "was never indexed" if should_exist else "never left the index", loc = loc)
}

expect_indexed :: proc(client: ^testkit.Client, name: string, loc := #caller_location) {
	wait_for_names(client, name, true, loc)
}

expect_forgotten :: proc(client: ^testkit.Client, name: string, loc := #caller_location) {
	wait_for_names(client, name, false, loc)
}

@(private = "file")
connect_with_index :: proc(t: ^testing.T, source: string) -> ^testkit.Client {
	return connect(t, source, service_options({indexing.SERVICE}, {{methods = INDEX_READERS}}))
}

@(test)
the_index_covers_the_workspace_and_every_collection :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := connect_with_index(t, "\n=== main.odin\npackage main\n\nstart :: 1\n=== game/player.odin\npackage game\n")
	defer testkit.disconnect(client)
	expect_indexed(client, "core:strings.to_upper")
	names, _ := testkit.request_result(client, "test/namesInIndex", struct {}{}, []string)
	for name in ([]string{"start", "main", "game", "core:encoding/json", "core:encoding/json.Value", "base:runtime.Context", "vendor:raylib.InitWindow"}) {
		testing.expectf(t, slice.contains(names, name), "%s is missing", name)
	}
	testing.expect(t, slice.contains(names, "core:strings.only_on_windows") == (ODIN_OS == .Windows))
}

@(test)
a_new_collection_or_target_builds_the_index_again :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := connect_with_index(t, "\n=== main.odin\npackage main\n\nwhen CHEATS { fly :: 1 }\nCHEATS :: #config(CHEATS, false)\n=== libs/engine/render/render.odin\npackage render\n=== libs/engine/engine.odin\npackage engine\n")
	defer testkit.disconnect(client)
	expect_indexed(client, "core:fmt")
	target := fmt.tprintf(`{{"odin_root": %q, "target": "windows_amd64"}}`, testkit.fixture_root())
	testkit.change_on_disk(client, "ravenls.json5", target)
	expect_indexed(client, "core:strings.only_on_windows")
	defines := fmt.tprintf(`{{"odin_root": %q, "target": "windows_amd64", "defines": {{"CHEATS": true}}}}`, testkit.fixture_root())
	testkit.change_on_disk(client, "ravenls.json5", defines)
	expect_indexed(client, "fly")
	settings := fmt.tprintf(`{{"odin_root": %q, "target": "windows_amd64", "defines": {{"CHEATS": true}}, "collections": {{"engine": "libs/engine"}}}}`, testkit.fixture_root())
	testkit.change_on_disk(client, "ravenls.json5", settings)
	expect_indexed(client, "engine:render")
	expect_indexed(client, "engine:.")
	expect_indexed(client, "core:strings.only_on_windows")
	expect_indexed(client, "fly")
}

@(test)
the_index_follows_the_folders_that_are_open :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := strings.concatenate({"\n=== first/ravenls.json5\n", testkit.odin_root_config(testkit.fixture_root()), "\n=== first/main.odin\npackage first\n\none :: 1\n=== second/main.odin\npackage second\n\ntwo :: 1\n=== second/libs/engine/engine.odin\npackage engine\n\ndraw :: 1\n"})
	client := connect_with_index(t, source)
	defer testkit.disconnect(client)
	expect_indexed(client, "two")
	testkit.change_folders(client, added = {"first"}, removed = {""})
	expect_forgotten(client, "two")
	expect_indexed(client, "one")

	testkit.write_file(client.directory, "second/ravenls.json5", fmt.tprintf(`{{"odin_root": %q, "collections": {{"engine": "libs/engine"}}}}`, testkit.fixture_root()))
	testkit.open_document(client, "second/main.odin", "package second\n\ntwo_unsaved :: 1\n")
	testkit.change_folders(client, added = {"second"}, removed = {"first"})
	expect_indexed(client, "two_unsaved")
	expect_indexed(client, "engine:..draw")
	expect_forgotten(client, "one")
	expect_forgotten(client, "two")
}

@(private = "file")
EXCLUDING :: `{{"odin_root": %q, "exclude": ["build", "vendored/old"], "collections": {{"engine": "build/engine"}}}}`

@(test)
excluded_folders_stay_out_of_the_index :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := connect_with_index(t, `
=== main.odin
package main

start :: 1
=== build/made.odin
package made

made :: 1
=== game/build/deep/deep.odin
package deep

deep :: 1
=== vendored/old/old.odin
package old

old :: 1
=== vendored/new/new.odin
package new

new_one :: 1
=== build/engine/render/render.odin
package render

draw :: 1
`)
	defer testkit.disconnect(client)
	for name in ([]string{"made", "deep", "old", "new_one", "start"}) {
		expect_indexed(client, name)
	}
	testkit.change_on_disk(client, "ravenls.json5", fmt.tprintf(EXCLUDING, testkit.fixture_root()))
	for name in ([]string{"made", "deep", "old"}) {
		expect_forgotten(client, name)
	}
	for name in ([]string{"new_one", "start", "engine:render.draw", "core:strings.to_upper"}) {
		expect_indexed(client, name)
	}

	testkit.change_on_disk(client, "build/made.odin", "package made\n\nmade_again :: 1\n")
	testkit.tell_changed_on_disk(client, "vendored/old")
	testkit.tell_changed_on_disk(client, "game")
	testkit.change_on_disk(client, "build/engine/render/render.odin", "package render\n\npaint :: 1\n")
	expect_indexed(client, "engine:render.paint")
	testkit.write_file(client.directory, "build/engine/render/render.odin", "package render\n\nspray :: 1\n")
	testkit.tell_changed_on_disk(client, "build")
	expect_indexed(client, "engine:render.spray")
	names, _ := testkit.request_result(client, "test/namesInIndex", struct {}{}, []string)
	for name in ([]string{"made", "made_again", "deep", "old"}) {
		testing.expectf(t, !slice.contains(names, name), "%s is in the index", name)
	}

	testkit.open_document(client, "build/made.odin", "package made\n\nopened :: 1\n")
	expect_indexed(client, "opened")
	testkit.close_document(client, "build/made.odin")
	expect_forgotten(client, "opened")
}

@(test)
the_index_follows_unsaved_text_until_the_file_is_closed :: proc(t: ^testing.T) {
	client := connect_with_index(t, "\n=== main.odin\npackage main\n\nsaved :: 1\n")
	defer testkit.disconnect(client)
	expect_indexed(client, "saved")
	testkit.open_document(client, "main.odin", "package main\n\nopened :: 1\n")
	expect_indexed(client, "opened")
	testkit.change_document(client, "main.odin", "package main\n\ntyped :: 1\n")
	expect_indexed(client, "typed")
	expect_forgotten(client, "opened")
	testkit.change_on_disk(client, "main.odin", "package main\n\nbehind_the_editor :: 1\n")
	testkit.change_document(client, "main.odin", "package main\n\nlast :: 1\n")
	expect_indexed(client, "last")
	expect_forgotten(client, "behind_the_editor")
	testkit.close_document(client, "main.odin")
	expect_indexed(client, "behind_the_editor")
	expect_forgotten(client, "last")
}

@(test)
text_typed_before_the_index_is_ready_is_not_lost :: proc(t: ^testing.T) {
	client := connect_with_index(t, "\n=== main.odin\npackage main\n\nsaved :: 1\n")
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package main\n\ntyped :: 1\n")
	expect_indexed(client, "typed")
	expect_indexed(client, "core:fmt")
	expect_indexed(client, "typed")
	expect_forgotten(client, "saved")
}

@(test)
saved_text_stays_when_the_file_is_closed :: proc(t: ^testing.T) {
	client := connect_with_index(t, "\n=== main.odin\npackage main\n\nsaved :: 1\n")
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package main\n\nnewer :: 1\n")
	expect_indexed(client, "newer")
	testkit.save_document(client, "main.odin")
	testkit.close_document(client, "main.odin")
	testkit.change_on_disk(client, "other.odin", "package main\n\nmarker :: 1\n")
	expect_indexed(client, "marker")
	expect_indexed(client, "newer")
	expect_forgotten(client, "saved")
}

@(private = "file")
delete_on_disk :: proc(client: ^testkit.Client, path: string) {
	_ = os.remove_all(testkit.path_in(client.directory, path, context.temp_allocator))
	testkit.tell_changed_on_disk(client, path)
}

@(test)
files_and_folders_on_disk_come_and_go :: proc(t: ^testing.T) {
	client := connect_with_index(t, "\n=== main.odin\npackage main\n=== game/player.odin\npackage game\n\nheal :: 1\n=== game/ai/enemy.odin\npackage ai\n\nattack :: 1\n")
	defer testkit.disconnect(client)
	expect_indexed(client, "attack")
	testkit.change_on_disk(client, "tools/tool.odin", "package tools\n\nhammer :: 1\n")
	expect_indexed(client, "hammer")
	expect_indexed(client, "tools")
	delete_on_disk(client, "tools/tool.odin")
	expect_forgotten(client, "hammer")
	expect_forgotten(client, "tools")

	old, new := testkit.path_in(client.directory, "game", context.temp_allocator), testkit.path_in(client.directory, "play", context.temp_allocator)
	testing.expect(t, os.rename(old, new) == nil)
	testkit.tell_changed_on_disk(client, "game")
	testkit.tell_changed_on_disk(client, "play")
	expect_indexed(client, "heal")
	expect_indexed(client, "attack")
	delete_on_disk(client, "play")
	expect_forgotten(client, "heal")
	expect_forgotten(client, "attack")
}

@(test)
hidden_folders_and_unknown_places_stay_out_of_the_index :: proc(t: ^testing.T) {
	client := connect_with_index(t, "package main\n")
	defer testkit.disconnect(client)
	expect_indexed(client, "main")
	testkit.change_on_disk(client, ".cache/copy.odin", "package copy\n\ncopied :: 1\n")
	testkit.change_on_disk(client, "../ravenls-outside.odin", "package outside\n\noutside :: 1\n")
	testkit.change_on_disk(client, "last.odin", "package main\n\nmarker :: 1\n")
	expect_indexed(client, "marker")
	expect_forgotten(client, "copied")
	expect_forgotten(client, "outside")

	testkit.open_document(client, "../ravenls-outside.odin", "package outside\n\nvisited :: 1\n")
	expect_indexed(client, "visited")
	testkit.close_document(client, "../ravenls-outside.odin")
	expect_forgotten(client, "visited")
	expect_forgotten(client, "outside")
	_ = os.remove(testkit.path_in(client.directory, "../ravenls-outside.odin", context.temp_allocator))
}

@(private = "file")
Work :: struct {
	run:     proc(data: rawptr, stop: ^cancellation.Token),
	discard: proc(data: rawptr),
	data:    rawptr,
	urgency: threads.Urgency,
}

@(private = "file")
Posted_Call :: struct {
	run:  proc(data: rawptr, owner: ^service.Owner),
	data: rawptr,
}

@(private = "file")
Fake_Server :: struct {
	host:      service.Host,
	owner:     service.Owner,
	view:      snapshot.View,
	indexes:   arenas.Pool,
	settings:  arenas.Pool,
	sources:   arenas.Pool,
	store:     files.Store,
	submitted: [dynamic]Work,
	published: [dynamic]string,
	latest:    ^index.Snapshot,
	service:   rawptr,
	posted:    [dynamic]Posted_Call,

	holds_posted_calls:   bool,
	arenas_made_by_owner: int,
}

@(private = "file")
start_fake_server :: proc() -> ^Fake_Server {
	context.allocator = runtime.heap_allocator()
	fake := new(Fake_Server)
	arenas.init(&fake.indexes, index.ARENA_LIMITS)
	arenas.init(&fake.settings, workspace.SETTINGS_ARENA_LIMITS)
	arenas.init(&fake.sources, syntax.ARENA_LIMITS)
	files.init_store(&fake.store, &fake.sources)
	fake.view.root = files.create_root(&fake.store)
	fake.submitted = make([dynamic]Work)
	fake.published = make([dynamic]string)
	fake.posted = make([dynamic]Posted_Call)
	fake.host = {
		allocator = context.allocator,
		index_pool = &fake.indexes,
		server = fake,
		procedures = {
			submit = proc(host: ^service.Host, run: proc(data: rawptr, stop: ^cancellation.Token), data: rawptr, discard: proc(data: rawptr)) {
				append(&(^Fake_Server)(host.server).submitted, Work{run, discard, data, .Background})
			},
			submit_urgent = proc(host: ^service.Host, run: proc(data: rawptr, stop: ^cancellation.Token), data: rawptr, discard: proc(data: rawptr), urgency: threads.Urgency) {
				append(&(^Fake_Server)(host.server).submitted, Work{run, discard, data, urgency})
			},
			post_to_owner = proc(host: ^service.Host, run: proc(data: rawptr, owner: ^service.Owner), data: rawptr, discard: proc(data: rawptr)) {
				fake := (^Fake_Server)(host.server)
				if fake.holds_posted_calls {
					append(&fake.posted, Posted_Call{run, data})
					return
				}
				kept := fake.latest
				if kept != nil {
					index.retain(kept)
				}
				before := arenas.live_count(&fake.indexes)
				run(data, &fake.owner)
				fake.arenas_made_by_owner += max(0, arenas.live_count(&fake.indexes) - before)
				if kept != nil {
					index.release(kept)
				}
			},
		},
	}
	fake.owner = {
		server = fake,
		procedures = {
			current_view = proc(owner: ^service.Owner) -> ^snapshot.View {
				return &(^Fake_Server)(owner.server).view
			},
			publish_index = proc(owner: ^service.Owner, published: ^index.Snapshot) {
				names := make([dynamic]string, context.temp_allocator)
				for found in index.exported(published, {is_prefix = true}, context.temp_allocator) {
					append(&names, strings.clone(found.name, context.temp_allocator))
				}
				line := strings.join(names[:], " ", context.temp_allocator)
				append(&(^Fake_Server)(owner.server).published, line if published.revision > 0 else strings.concatenate({line, " ..."}, context.temp_allocator))
				fake := (^Fake_Server)(owner.server)
				if fake.latest != nil {
					index.release(fake.latest)
				}
				fake.latest = published
			},
		},
	}
	fake.service = indexing.SERVICE.start(&fake.host)
	return fake
}

@(private = "file")
stop_fake_server :: proc(t: ^testing.T, fake: ^Fake_Server, loc := #caller_location) {
	for work in fake.submitted {
		work.discard(work.data)
	}
	indexing.SERVICE.stop(fake.service)
	if fake.latest != nil {
		index.release(fake.latest)
	}
	files.release(fake.view.root)
	delete(fake.view.open_files, runtime.heap_allocator())
	files.destroy_store(&fake.store)
	testing.expect_value(t, arenas.live_count(&fake.indexes), 0, loc = loc)
	testing.expect_value(t, arenas.live_count(&fake.settings), 0, loc = loc)
	testing.expect_value(t, arenas.live_count(&fake.sources), 0, loc = loc)
	arenas.destroy(&fake.indexes)
	arenas.destroy(&fake.settings)
	arenas.destroy(&fake.sources)
	delete(fake.submitted)
	delete(fake.published)
	delete(fake.posted)
	free(fake, runtime.heap_allocator())
}

@(private = "file")
run_work :: proc(fake: ^Fake_Server, number: int) {
	work := fake.submitted[number]
	ordered_remove(&fake.submitted, number)
	stop: cancellation.Token
	work.run(work.data, &stop)
}

@(private = "file")
run_all_work :: proc(fake: ^Fake_Server) {
	for len(fake.submitted) > 0 {
		run_work(fake, 0)
	}
}

@(private = "file")
run_posted_calls :: proc(fake: ^Fake_Server) {
	fake.holds_posted_calls = false
	for call in fake.posted {
		call.run(call.data, &fake.owner)
	}
	clear(&fake.posted)
}

@(private = "file")
use_settings :: proc(fake: ^Fake_Server, workspace_path, library_path: string, check_flags: []string = nil, excluded: []string = nil) {
	settings := workspace.load_settings(&fake.settings, {workspace_path})
	defer workspace.release_settings(settings)
	library := workspace.canonical_path(library_path, context.temp_allocator)
	settings.collections = slice.clone([]workspace.Collection{{"core", library}}, context.temp_allocator)
	settings.check_flags = check_flags
	settings.excluded = excluded
	indexing.SERVICE.settings_changed(fake.service, &fake.owner, settings)
}

@(private = "file")
create_project :: proc(source: string) -> string {
	files, _ := testkit.parse_project(source)
	return testkit.create_directory(files)
}

@(test)
libraries_are_loaded_from_the_cache_until_a_file_of_theirs_changes :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("package main\n")
	defer testkit.remove_directory(project)
	library := create_project("=== fmt/fmt.odin\npackage fmt\n\nfirst :: 1\n")
	defer testkit.remove_directory(library)
	cache := create_project("")
	defer testkit.remove_directory(cache)
	source := testkit.path_in(library, "fmt/fmt.odin")
	long_ago := time.time_add(time.now(), -time.Hour)
	testing.expect_value(t, os.change_times(source, long_ago, long_ago), nil)

	index_once :: proc(t: ^testing.T, project, library, cache, expected: string, loc := #caller_location) {
		fake := start_fake_server()
		defer stop_fake_server(t, fake)
		fake.host.cache_directory = cache
		use_settings(fake, project, library)
		run_all_work(fake)
		testing.expect_value(t, len(index.exported(fake.latest, {name = expected})), 1, loc = loc)
	}

	index_once(t, project, library, cache, "first")
	testkit.write_file(library, "fmt/fmt.odin", "package fmt\n\nother :: 1\n")
	testing.expect_value(t, os.change_times(source, long_ago, long_ago), nil)
	index_once(t, project, library, cache, "first")
	testkit.write_file(library, "fmt/fmt.odin", "package fmt\n\nother :: 1\n")
	index_once(t, project, library, cache, "other")
	index_once(t, project, library, cache, "other")
}

@(private = "file")
use_collections :: proc(fake: ^Fake_Server, project: string, collections: []workspace.Collection, check_flags: []string = nil) {
	settings := workspace.load_settings(&fake.settings, {project})
	defer workspace.release_settings(settings)
	settings.collections = slice.clone(collections, context.temp_allocator)
	settings.odin_root = ""
	settings.check_flags = check_flags
	indexing.SERVICE.settings_changed(fake.service, &fake.owner, settings)
}

@(test)
a_collection_added_beside_a_nested_one_indexes_nothing_twice :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("package main\n")
	defer testkit.remove_directory(project)
	library := workspace.canonical_path(create_project("=== gfx/g.odin\npackage gfx\n\nnested_name :: 1\n=== snd/s.odin\npackage snd\n\nsnd_name :: 1\n"))
	defer testkit.remove_directory(library)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	libs := workspace.Collection{"libs", library}
	gfx := workspace.Collection{"gfx", testkit.path_in(library, "gfx")}
	snd := workspace.Collection{"snd", testkit.path_in(library, "snd")}
	use_collections(fake, project, {gfx, libs})
	run_all_work(fake)
	testing.expect_value(t, len(index.exported(fake.latest, {name = "nested_name"})), 1)
	use_collections(fake, project, {gfx, libs, snd})
	run_all_work(fake)
	testing.expect_value(t, len(index.exported(fake.latest, {name = "nested_name"})), 1)
}

@(test)
imports_follow_a_collection_that_is_pointed_elsewhere :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("package main\n")
	defer testkit.remove_directory(project)
	a := workspace.canonical_path(create_project("=== x/x.odin\npackage x\n\nimport \"b:y\"\n\nuse :: proc(v: y.T) {}\n"))
	defer testkit.remove_directory(a)
	importer := testkit.path_in(a, "x/x.odin")
	b1 := workspace.canonical_path(create_project("=== y/y.odin\npackage y\n\nT :: struct {}\n"))
	defer testkit.remove_directory(b1)
	b2 := workspace.canonical_path(create_project("=== y/y.odin\npackage y\n\nT :: struct {}\n"))
	defer testkit.remove_directory(b2)
	cache := create_project("")
	defer testkit.remove_directory(cache)
	{
		fake := start_fake_server()
		defer stop_fake_server(t, fake)
		fake.host.cache_directory = cache
		use_collections(fake, project, {{"a", a}, {"b", b1}})
		run_all_work(fake)
		testing.expect(t, index.is_path_importing(fake.latest, importer, testkit.path_in(b1, "y")))
		use_collections(fake, project, {{"a", a}, {"b", b2}})
		run_all_work(fake)
		testing.expect(t, index.is_path_importing(fake.latest, importer, testkit.path_in(b2, "y")), "carried: import does not point at the new folder")
		testing.expect(t, !index.is_path_importing(fake.latest, importer, testkit.path_in(b1, "y")), "carried: import still points at the old folder")
	}
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	fake.host.cache_directory = cache
	use_collections(fake, project, {{"a", a}, {"b", b2}})
	run_all_work(fake)
	testing.expect(t, index.is_path_importing(fake.latest, importer, testkit.path_in(b2, "y")), "cached: import does not point at the new folder")
	testing.expect(t, !index.is_path_importing(fake.latest, importer, testkit.path_in(b1, "y")), "cached: import still points at the old folder")
}

@(test)
a_large_update_knows_the_types_a_package_declares_again :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("package main\n")
	defer testkit.remove_directory(project)
	library := create_project("=== fmt/fmt.odin\npackage fmt\n")
	defer testkit.remove_directory(library)
	types_of :: proc(fake: ^Fake_Server) -> (types: map[string]int) {
		for found in index.exported(fake.latest, {name = "take_", is_prefix = true}) {
			types[found.type] += 1
		}
		return
	}
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, project, library)
	run_all_work(fake)
	root := workspace.canonical_path(project)
	paths := make([dynamic]string)
	testkit.write_file(project, "many/types.odin", "package many\n\nMaybe :: struct {}\n")
	append(&paths, testkit.path_in(root, "many/types.odin"))
	for i in 0 ..< 200 {
		path := fmt.tprintf("many/file_%d.odin", i)
		testkit.write_file(project, path, fmt.tprintf("package many\n\ntake_%d :: proc(m: Maybe) {{}}\n", i))
		append(&paths, testkit.path_in(root, path))
	}
	indexing.SERVICE.files_changed(fake.service, &fake.owner, paths[:])
	run_all_work(fake)
	fresh := start_fake_server()
	defer stop_fake_server(t, fresh)
	use_settings(fresh, project, library)
	run_all_work(fresh)
	testing.expectf(t, len(types_of(fake)) == len(types_of(fresh)), "updated %v, fresh %v", types_of(fake), types_of(fresh))
}

@(test)
a_library_change_survives_settings_that_change_back_at_once :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("package main\n")
	defer testkit.remove_directory(project)
	library := create_project("=== fmt/fmt.odin\npackage fmt\n\nbefore :: 1\n")
	defer testkit.remove_directory(library)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, project, library)
	run_all_work(fake)
	testkit.write_file(library, "fmt/fmt.odin", "package fmt\n\nafter :: 1\n")
	indexing.SERVICE.files_changed(fake.service, &fake.owner, {testkit.path_in(workspace.canonical_path(library), "fmt/fmt.odin")})
	use_settings(fake, project, library, {"-debug"})
	run_work(fake, 0)
	use_settings(fake, project, library)
	run_all_work(fake)
	testing.expect_value(t, len(index.exported(fake.latest, {name = "after"})), 1)
	testing.expect_value(t, len(index.exported(fake.latest, {name = "before"})), 0)
}

@(test)
a_rebuild_reads_again_a_library_that_changed_unnoticed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("package main\n")
	defer testkit.remove_directory(project)
	library := create_project("=== fmt/fmt.odin\npackage fmt\n\nbefore :: 1\n")
	defer testkit.remove_directory(library)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, project, library)
	run_all_work(fake)
	testkit.write_file(library, "fmt/fmt.odin", "package fmt\n\nafter_it_changed :: 1\n")

	use_settings(fake, project, library, excluded = {testkit.path_in(workspace.canonical_path(project), "skipped")})
	run_all_work(fake)

	testing.expect_value(t, len(index.exported(fake.latest, {name = "after_it_changed"})), 1)
}

@(test)
settings_that_only_change_the_workspace_keep_the_libraries :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("=== main.odin\npackage main\n\nstart :: 1\n=== skipped/s.odin\npackage skipped\n\nskipped_name :: 1\n")
	defer testkit.remove_directory(project)
	library := create_project("=== fmt/fmt.odin\npackage fmt\n\nbefore :: 1\n")
	defer testkit.remove_directory(library)
	source := testkit.path_in(library, "fmt/fmt.odin")
	long_ago := time.time_add(time.now(), -time.Hour)
	testing.expect_value(t, os.change_times(source, long_ago, long_ago), nil)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, project, library)
	run_all_work(fake)
	testkit.write_file(library, "fmt/fmt.odin", "package fmt\n\nafter_ :: 1\n")
	testing.expect_value(t, os.change_times(source, long_ago, long_ago), nil)

	use_settings(fake, project, library, excluded = {testkit.path_in(workspace.canonical_path(project), "skipped")})
	run_all_work(fake)

	testing.expect_value(t, len(index.exported(fake.latest, {name = "before"})), 1)
	testing.expect_value(t, len(index.exported(fake.latest, {name = "start"})), 1)
	testing.expect_value(t, len(index.exported(fake.latest, {name = "skipped_name"})), 0)
}

@(test)
the_workspace_is_published_before_the_libraries_are_read :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("package main\n\nstart :: 1\n")
	defer testkit.remove_directory(project)
	library := create_project("\n=== fmt/fmt.odin\npackage fmt\n\nprint :: 1\n")
	defer testkit.remove_directory(library)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, project, library)
	run_all_work(fake)
	expect_lines(t, fake.published[:], {"start ...", "start print"})

	use_settings(fake, project, library, {"-vet"})
	testing.expect_value(t, len(fake.submitted), 0)
	other_library := create_project("\n=== os/os.odin\npackage os\n\nexit :: 1\n")
	defer testkit.remove_directory(other_library)
	use_settings(fake, project, other_library)
	run_all_work(fake)
	expect_lines(t, fake.published[:], {"start ...", "start print", "start exit"})
}

@(test)
an_index_of_old_settings_never_replaces_a_newer_one :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("package main\n")
	defer testkit.remove_directory(project)
	old := create_project("package old\n\nold :: 1\n")
	defer testkit.remove_directory(old)
	latest := create_project("package latest\n\nlatest :: 1\n")
	defer testkit.remove_directory(latest)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, project, old)
	run_work(fake, 0)
	old_work := slice.clone(fake.submitted[:])
	clear(&fake.submitted)
	use_settings(fake, project, latest)
	run_all_work(fake)
	append(&fake.submitted, ..old_work)
	run_all_work(fake)
	testing.expectf(t, slice.contains(fake.published[:], "latest"), "got %q", fake.published)
	for line in fake.published {
		testing.expectf(t, !strings.contains(line, "old"), "got %q", fake.published)
	}
}

@(test)
fast_typing_only_indexes_the_latest_text :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("package main\n\nstart :: 1\n")
	defer testkit.remove_directory(project)
	library := create_project("")
	defer testkit.remove_directory(library)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, project, library)
	run_all_work(fake)
	clear(&fake.published)

	path := workspace.canonical_path(testkit.path_in(project, "main.odin"))
	for name in ([]string{"a", "b", "c", "d"}) {
		file := syntax.create(&fake.sources, path, 1, fmt.tprintf("package main\n\n%s :: 1\n", name))
		indexing.SERVICE.document_changed(fake.service, &fake.owner, file)
		syntax.release(file)
	}
	run_all_work(fake)
	expect_lines(t, fake.published[:], {"a", "d"})
}

@(test)
work_that_is_discarded_frees_everything :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("package main\n")
	defer testkit.remove_directory(project)
	library := create_project("\n=== a/a.odin\npackage a\n")
	defer testkit.remove_directory(library)
	for steps in 0 ..< 3 {
		fake := start_fake_server()
		use_settings(fake, project, library)
		for _ in 0 ..< steps {
			run_work(fake, 0)
		}
		stop_fake_server(t, fake)
	}
}

@(test)
the_index_never_waits_behind_other_programs :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("package main\n")
	defer testkit.remove_directory(project)
	library := create_project("package library\n")
	defer testkit.remove_directory(library)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	expect_urgent :: proc(t: ^testing.T, fake: ^Fake_Server, loc := #caller_location) {
		testing.expect(t, len(fake.submitted) > 0, loc = loc)
		for work in fake.submitted {
			testing.expect_value(t, work.urgency, threads.Urgency.Requested, loc = loc)
		}
	}
	use_settings(fake, project, library)
	expect_urgent(t, fake)
	run_work(fake, 0)
	expect_urgent(t, fake)
	run_all_work(fake)
	indexing.SERVICE.files_changed(fake.service, &fake.owner, {"/anywhere/file.odin"})
	expect_urgent(t, fake)
}

@(private = "file")
tell_all_changed_on_disk :: proc(client: ^testkit.Client, paths: ..string) {
	events := make([]lsp.File_Event, len(paths), context.temp_allocator)
	for path, i in paths {
		events[i] = {testkit.uri_in(client, path), .Changed}
	}
	testkit.notify(client, "workspace/didChangeWatchedFiles", lsp.Did_Change_Watched_Files_Params{events})
}

@(private = "file")
expect_settled_names :: proc(client: ^testkit.Client, expected: ..string, loc := #caller_location) {
	@(static) count: int
	marker := fmt.tprintf("marker_%d", sync.atomic_add(&count, 1))
	testkit.change_on_disk(client, "marker.odin", fmt.tprintf("package main\n\n%s :: 1\n", marker))
	expect_indexed(client, marker, loc)
	names, _ := testkit.request_result(client, "test/namesInIndex", struct {}{}, []string, loc)
	own := make([dynamic]string, context.temp_allocator)
	for name in names {
		if !strings.contains(name, ":") && name != marker {
			append(&own, name)
		}
	}
	expect_lines(client.t, own[:], expected, loc)
}

@(private = "file")
FOLDERS :: "\n=== main.odin\npackage main\n=== a/one.odin\npackage a\n\nsaved :: 1\n=== a/b/two.odin\npackage b\n\ndeep :: 1\n"

@(test)
a_folder_event_leaves_unsaved_text_alone :: proc(t: ^testing.T) {
	client := connect_with_index(t, FOLDERS)
	defer testkit.disconnect(client)
	expect_indexed(client, "core:fmt")
	testkit.open_document(client, "a/one.odin", "package a\n\ntyped :: 1\n")
	expect_indexed(client, "typed")
	tell_all_changed_on_disk(client, "a")
	expect_settled_names(client, "main", "a", "b", "deep", "typed")
	delete_on_disk(client, "a")
	expect_settled_names(client, "main", "a", "typed")
	testkit.close_document(client, "a/one.odin")
	expect_settled_names(client, "main")
}

@(test)
events_for_a_folder_and_what_is_inside_index_every_file_once :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project(FOLDERS)
	defer testkit.remove_directory(project)
	library := create_project("")
	defer testkit.remove_directory(library)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, project, library)
	run_all_work(fake)
	clear(&fake.published)
	root := workspace.canonical_path(project)
	for folder in ([]string{"main.odin", "a/b", "a"}) {
		indexing.SERVICE.files_changed(fake.service, &fake.owner, {testkit.path_in(root, folder)})
	}
	run_all_work(fake)
	expect_lines(t, fake.published[:], {"deep saved", "deep saved"})
}

@(test)
a_linked_file_belongs_to_one_package :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	outside := create_project("\n=== shared.odin\npackage shared\n\nshared :: 1\n=== late.odin\npackage late\n\nlate :: 1\n")
	defer testkit.remove_directory(outside)
	project := create_project("\n=== a/one.odin\npackage a\n\none :: 1\n=== b/two.odin\npackage b\n\ntwo :: 1\n")
	defer testkit.remove_directory(project)
	library := create_project("")
	defer testkit.remove_directory(library)
	link :: proc(t: ^testing.T, outside, name, project, folder: string) -> string {
		target := workspace.canonical_path(testkit.path_in(outside, name))
		testing.expect(t, testkit.create_link(target, testkit.path_in(project, strings.concatenate({folder, "/", name}))) == nil)
		return target
	}
	shared := link(t, outside, "shared.odin", project, "a")
	_ = link(t, outside, "shared.odin", project, "b")
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, project, library)
	run_all_work(fake)
	home := workspace.canonical_path(testkit.path_in(project, "a"))
	expect_home :: proc(t: ^testing.T, fake: ^Fake_Server, name, home: string, loc := #caller_location) {
		found := index.exported(fake.latest, {name = name})
		if testing.expect_value(t, len(found), 1, loc = loc) {
			testing.expect_value(t, found[0].pkg.directory, home, loc = loc)
		}
	}
	expect_home(t, fake, "shared", home)

	file := syntax.create(&fake.sources, shared, 1, "package shared\n\nedited :: 1\n")
	defer syntax.release(file)
	indexing.SERVICE.document_changed(fake.service, &fake.owner, file)
	run_all_work(fake)
	expect_home(t, fake, "edited", home)
	testing.expect_value(t, len(index.exported(fake.latest, {name = "shared"})), 0)

	_ = link(t, outside, "late.odin", project, "a")
	indexing.SERVICE.files_changed(fake.service, &fake.owner, {home})
	run_all_work(fake)
	expect_home(t, fake, "late", home)
}

@(test)
all_files_of_a_package_know_its_own_types :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	filler := strings.repeat("// nothing to see here\n", 1 << 16)
	project := create_project(strings.concatenate({"\n=== a/large.odin\npackage a\n\nint :: i32\n", filler, "=== a/small.odin\npackage a\n\nheal :: proc(amount: int) {}\n"}))
	defer testkit.remove_directory(project)
	library := create_project("")
	defer testkit.remove_directory(library)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, project, library)
	run_all_work(fake)
	testing.expect_value(t, len(index.procedures_accepting(fake.latest, {type = "i32"})), 1)
	testing.expect_value(t, len(index.procedures_accepting(fake.latest, {type = "int"})), 0)
}

@(test)
the_owner_only_swaps_the_index_after_an_edit :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project(FOLDERS)
	defer testkit.remove_directory(project)
	library := create_project("")
	defer testkit.remove_directory(library)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, project, library)
	run_all_work(fake)
	fake.arenas_made_by_owner = 0
	indexing.SERVICE.files_changed(fake.service, &fake.owner, {testkit.path_in(workspace.canonical_path(project), "a/one.odin")})
	run_all_work(fake)
	testing.expect_value(t, fake.arenas_made_by_owner, 0)
}

@(test)
a_change_of_many_files_never_reads_the_libraries_again :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for tells_folder in ([]bool{false, true}) {
		project := create_project("package main\n\nstart :: 1\n")
		defer testkit.remove_directory(project)
		library := create_project("=== fmt/fmt.odin\npackage fmt\n\nbefore :: 1\n")
		defer testkit.remove_directory(library)
		fake := start_fake_server()
		defer stop_fake_server(t, fake)
		use_settings(fake, project, library)
		run_all_work(fake)
		root := workspace.canonical_path(project)
		open := syntax.create(&fake.sources, testkit.path_in(root, "main.odin"), 1, "package main\n\ntyped :: 1\n")
		defer syntax.release(open)
		opened := files.open_document(fake.view.root, open)
		files.release(fake.view.root)
		fake.view.root = opened
		delete(fake.view.open_files, runtime.heap_allocator())
		fake.view.open_files = files.open_files(opened, runtime.heap_allocator())
		indexing.SERVICE.document_changed(fake.service, &fake.owner, open)
		run_all_work(fake)
		testkit.write_file(library, "fmt/fmt.odin", "package fmt\n\nafter :: 1\n")
		for i in 0 ..< 1300 {
			path := fmt.tprintf("many/%d/file_%d.odin", i % 5, i)
			testkit.write_file(project, path, fmt.tprintf("package many\n\nname_%d :: 1\n", i))
			if !tells_folder {
				indexing.SERVICE.files_changed(fake.service, &fake.owner, {testkit.path_in(root, path)})
			}
		}
		if tells_folder {
			indexing.SERVICE.files_changed(fake.service, &fake.owner, {testkit.path_in(root, "many")})
		}
		jobs := 0
		for ; len(fake.submitted) > 0 && jobs < 200; jobs += 1 {
			run_work(fake, 0)
		}
		testing.expect_value(t, len(fake.submitted), 0)
		testing.expectf(t, jobs > 1, "one task read all files (folder: %v)", tells_folder)
		testing.expect_value(t, len(index.exported(fake.latest, {name = "name_", is_prefix = true})), 1300)
		testing.expect_value(t, len(index.exported(fake.latest, {name = "typed"})), 1)
		testing.expect_value(t, len(index.exported(fake.latest, {name = "start"})), 0)
		testing.expect_value(t, len(index.exported(fake.latest, {name = "before"})), 1)
		testing.expect_value(t, len(index.exported(fake.latest, {name = "after"})), 0)
	}
}

@(private = "file")
Three_Projects :: struct {
	project, old, latest: string,
}

@(private = "file")
create_three_projects :: proc() -> Three_Projects {
	return {create_project("package main\n\nstart :: 1\n"), create_project("package old\n\nold :: 1\n"), create_project("package latest\n\nlatest :: 1\n")}
}

@(private = "file")
remove_three_projects :: proc(projects: Three_Projects) {
	testkit.remove_directory(projects.project)
	testkit.remove_directory(projects.old)
	testkit.remove_directory(projects.latest)
}

@(test)
a_finished_index_of_old_settings_is_not_published :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	projects := create_three_projects()
	defer remove_three_projects(projects)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	fake.holds_posted_calls = true
	use_settings(fake, projects.project, projects.old)
	run_all_work(fake)
	use_settings(fake, projects.project, projects.latest)
	run_posted_calls(fake)
	run_all_work(fake)
	expect_lines(t, fake.published[:], {"start ...", "start latest"})
}

@(test)
an_update_of_an_old_index_is_not_published :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	projects := create_three_projects()
	defer remove_three_projects(projects)
	for finishes_first in ([]bool{false, true}) {
		fake := start_fake_server()
		defer stop_fake_server(t, fake)
		use_settings(fake, projects.project, projects.old)
		run_all_work(fake)
		clear(&fake.published)
		indexing.SERVICE.files_changed(fake.service, &fake.owner, {testkit.path_in(workspace.canonical_path(projects.project), "main.odin")})
		update := fake.submitted[0]
		clear(&fake.submitted)
		use_settings(fake, projects.project, projects.latest)
		if finishes_first {
			run_all_work(fake)
		}
		inject_at(&fake.submitted, 0, update)
		run_all_work(fake)
		expect_lines(t, fake.published[:], {"start latest"})
	}
}

@(test)
new_settings_stop_the_reading_for_old_ones :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	projects := create_three_projects()
	defer remove_three_projects(projects)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, projects.project, projects.old)
	run_work(fake, 0)
	use_settings(fake, projects.project, projects.latest)
	before := arenas.live_count(&fake.indexes)
	run_work(fake, 0)
	testing.expect_value(t, arenas.live_count(&fake.indexes), before)
}

@(test)
a_file_belongs_to_the_innermost_collection :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := connect_with_index(t, "\n=== main.odin\npackage main\n=== libs/engine/render/render.odin\npackage render\n=== libs/tools/tool.odin\npackage tools\n")
	defer testkit.disconnect(client)
	settings := fmt.tprintf(`{{"odin_root": %q, "collections": {{"a": "libs", "engine": "libs/engine", "z": "libs"}}}}`, testkit.fixture_root())
	testkit.change_on_disk(client, "ravenls.json5", settings)
	expect_indexed(client, "engine:render")
	testkit.change_on_disk(client, "libs/engine/sound/sound.odin", "package sound\n")
	expect_indexed(client, "engine:sound")
	names, _ := testkit.request_result(client, "test/namesInIndex", struct {}{}, []string)
	testing.expect(t, !slice.contains(names, "a:engine/render") && !slice.contains(names, "a:engine/sound"))
}

@(test)
hidden_files_stay_out_of_the_index :: proc(t: ^testing.T) {
	client := connect_with_index(t, "\n=== main.odin\npackage main\n=== .copy.odin\npackage main\n\ncopied :: 1\n")
	defer testkit.disconnect(client)
	expect_indexed(client, "core:fmt")
	expect_settled_names(client, "main")
	testkit.change_on_disk(client, ".copy.odin", "package main\n\ncopied_again :: 1\n")
	expect_settled_names(client, "main")
}

@(test)
hidden_files_are_not_even_searched_for_names :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := create_project("\n=== main.odin\npackage main\n=== .copy.odin\npackage main\n\ncopied :: 1\n")
	defer testkit.remove_directory(project)
	library := create_project("")
	defer testkit.remove_directory(library)
	fake := start_fake_server()
	defer stop_fake_server(t, fake)
	use_settings(fake, project, library)
	run_all_work(fake)
	testing.expect_value(t, len(index.files_mentioning(fake.latest, "copied")), 0)
}
