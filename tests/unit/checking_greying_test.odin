package unit_tests

import "../../src/arenas"
import "../../src/cancellation"
import "../../src/lsp"
import "../../src/service"
import "../../src/services/checking"
import "../../src/snapshot"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "base:runtime"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"

@(private = "file")
Greyed_Editor :: struct {
	host:      service.Host,
	owner:     service.Owner,
	client:    lsp.Client,
	view:      ^snapshot.View,
	settings:  arenas.Pool,
	listings:  arenas.Pool,
	documents: arenas.Pool,
	sources:   workspace.Sources,
	directory: string,
	service:   rawptr,

	mutex:     sync.Mutex,
	asked:     [dynamic]string,
	followed:  [dynamic]string,
}

@(test)
typing_in_a_body_greys_only_that_file :: proc(t: ^testing.T) {
	context.allocator = runtime.heap_allocator()
	editor := start_greyed_editor()
	defer stop_greyed_editor(editor)
	show_greyed(editor, "a.odin", 1, "package a\n\nLIMIT :: 1\n\nrun :: proc() {}\n")
	expect_greyed(t, editor, {"a.odin"})
	show_greyed(editor, "b.odin", 1, "package a\n\nwhen LIMIT > 1 {\n}\n")
	expect_greyed(t, editor, {"a.odin", "b.odin"})

	show_greyed(editor, "a.odin", 2, "package a\n\nLIMIT :: 1\n\nrun :: proc() { x := 1 }\n")
	expect_greyed(t, editor, {"a.odin"})

	show_greyed(editor, "a.odin", 3, "package a\n\nLIMIT :: 2\n\nrun :: proc() { x := 1 }\n")
	expect_greyed(t, editor, {"a.odin", "b.odin"})
}

@(test)
a_new_index_checks_the_coroutines_of_every_open_file_again :: proc(t: ^testing.T) {
	context.allocator = runtime.heap_allocator()
	editor := start_greyed_editor()
	defer stop_greyed_editor(editor)
	show_greyed(editor, "a.odin", 1, "package a\n")
	expect_greyed(t, editor, {"a.odin"})
	show_greyed(editor, "b.odin", 1, "package a\n")
	expect_greyed(t, editor, {"a.odin", "b.odin"})
	expect_followed(t, editor, {"a.odin", "b.odin"})
	for _ in 0 ..< 5 {
		checking.SERVICE.index_changed(editor.service, &editor.owner)
	}
	expect_followed(t, editor, {"a.odin", "b.odin"})
	expect_greyed(t, editor, {})
}

@(test)
coroutines_are_checked_for_clients_that_cannot_grey_code :: proc(t: ^testing.T) {
	context.allocator = runtime.heap_allocator()
	editor := start_greyed_editor(tags = nil)
	defer stop_greyed_editor(editor)
	show_greyed(editor, "a.odin", 1, "package a\n")
	expect_followed(t, editor, {"a.odin"})
	expect_greyed(t, editor, {})
}

@(private = "file")
start_greyed_editor :: proc(tags := []lsp.Diagnostic_Tag{.Unnecessary}) -> ^Greyed_Editor {
	editor := new(Greyed_Editor)
	editor.directory = workspace.canonical_path(testkit.create_directory(nil))
	testkit.configure_odin_root(editor.directory, ODIN_ROOT)
	arenas.init(&editor.settings, workspace.SETTINGS_ARENA_LIMITS)
	arenas.init(&editor.listings, workspace.LISTINGS_ARENA_LIMITS)
	arenas.init(&editor.documents, syntax.ARENA_LIMITS)
	workspace.init_sources(&editor.sources, &editor.documents)
	editor.asked = make([dynamic]string)
	editor.followed = make([dynamic]string)
	editor.client.capabilities.text_document.publish_diagnostics.tag_support.value_set = slice.clone(tags)
	editor.host = {
		client = &editor.client,
		allocator = context.allocator,
		server = editor,
		procedures = {
			coroutine_problems = proc(host: ^service.Host, view: ^snapshot.View, path: string, stop: ^cancellation.Token, allocator: runtime.Allocator) -> service.Coroutine_Problems {
				editor := (^Greyed_Editor)(host.server)
				sync.guard(&editor.mutex)
				append(&editor.followed, strings.clone(path[workspace.last_separator(path) + 1:]))
				return {}
			},
			inactive_code = proc(host: ^service.Host, view: ^snapshot.View, path: string, stop: ^cancellation.Token, allocator: runtime.Allocator) -> service.Inactive_Code {
				editor := (^Greyed_Editor)(host.server)
				sync.guard(&editor.mutex)
				append(&editor.asked, strings.clone(path[workspace.last_separator(path) + 1:]))
				return {}
			},
			notify = proc(host: ^service.Host, method: string, params: any) {},
			post_to_owner = proc(host: ^service.Host, run: proc(data: rawptr, owner: ^service.Owner), data: rawptr, discard: proc(data: rawptr)) {
				discard(data)
			},
		},
	}
	editor.owner = {
		server = editor,
		procedures = {
			current_view = proc(owner: ^service.Owner) -> ^snapshot.View {
				return (^Greyed_Editor)(owner.server).view
			},
		},
	}
	editor.view = view_of(editor, nil)
	editor.service = checking.SERVICE.start(&editor.host)
	return editor
}

@(private = "file")
view_of :: proc(editor: ^Greyed_Editor, open_files: []^syntax.File) -> ^snapshot.View {
	settings := workspace.load_settings(&editor.settings, {editor.directory})
	listings := workspace.create_listings(&editor.listings, settings.target, {})
	view := snapshot.create({settings = settings, listings = listings, sources = &editor.sources, open_files = open_files})
	workspace.release_settings(settings)
	workspace.release_listings(listings)
	return view
}

@(private = "file")
show_greyed :: proc(editor: ^Greyed_Editor, name: string, version: int, code: string) {
	path := testkit.path_in(editor.directory, name, context.temp_allocator)
	file := syntax.create(&editor.documents, path, version, code)
	defer syntax.release(file)
	open_files := make([dynamic]^syntax.File, context.temp_allocator)
	for other in editor.view.open_files {
		if other.path != path {
			append(&open_files, other)
		}
	}
	append(&open_files, file)
	previous := editor.view
	editor.view = view_of(editor, open_files[:])
	snapshot.release(previous)
	checking.SERVICE.document_changed(editor.service, &editor.owner, file)
}

@(private = "file")
expect_greyed :: proc(t: ^testing.T, editor: ^Greyed_Editor, names: []string, loc := #caller_location) {
	expect_asked(t, editor, &editor.asked, names, loc)
}

@(private = "file")
expect_followed :: proc(t: ^testing.T, editor: ^Greyed_Editor, names: []string, loc := #caller_location) {
	expect_asked(t, editor, &editor.followed, names, loc)
}

@(private = "file")
expect_asked :: proc(t: ^testing.T, editor: ^Greyed_Editor, asked: ^[dynamic]string, names: []string, loc: runtime.Source_Code_Location) {
	wait_for_greying(editor, asked, len(names))
	time.sleep(testkit.QUIET_TIME)
	sync.guard(&editor.mutex)
	slice.sort(asked[:])
	different := slice.unique(slice.clone(asked[:], context.temp_allocator)) if asked == &editor.followed else asked[:]
	testing.expectf(t, slice.equal(different, names), "asked about %v, not %v", asked[:], names, loc = loc)
	for name in asked {
		delete(name)
	}
	clear(asked)
}

@(private = "file")
wait_for_greying :: proc(editor: ^Greyed_Editor, asked: ^[dynamic]string, count: int) {
	for _ in 0 ..< 500 {
		if sync.guard(&editor.mutex); len(asked) >= count {
			return
		}
		time.sleep(10 * time.Millisecond)
	}
}

@(private = "file")
stop_greyed_editor :: proc(editor: ^Greyed_Editor) {
	checking.SERVICE.stop(editor.service)
	snapshot.release(editor.view)
	workspace.destroy_sources(&editor.sources)
	arenas.destroy(&editor.documents)
	arenas.destroy(&editor.listings)
	arenas.destroy(&editor.settings)
	delete(editor.client.capabilities.text_document.publish_diagnostics.tag_support.value_set)
	for name in editor.followed {
		delete(name)
	}
	delete(editor.followed)
	delete(editor.asked)
	os.remove_all(editor.directory)
	delete(editor.directory)
	free(editor)
}
