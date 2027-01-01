package unit_tests

import "../../src/files"
import "../../src/index"
import "../../src/services/indexing"
import "../../src/snapshot"
import "../../src/syntax"
import "../probes/index_methods"
import "../testkit"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
SOURCE :: `
=== main.odin
package main

import "game"

main :: proc() {
	größe := game.heal(5)
	broken := (
}
=== game/player.odin
package game

heal :: proc(amount: int) {}
=== game/player_windows.odin
package game

heal_all :: proc() { heal(1) }
=== game/ignored.odin
#+build windows
package game

cure :: proc() { heal(1) }
=== core/fmt/fmt.odin
package fmt

heal :: proc() {}
`

@(private = "file")
expect_mentions :: proc(t: ^testing.T, name: string, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, SOURCE, loc = loc)
	defer stop_index(indexed)
	lines := make([dynamic]string)
	for file in index.files_mentioning(indexed.snapshot, name) {
		append(&lines, file.path if file.is_active else strings.concatenate({file.path, " inactive"}))
	}
	slice.sort(lines[:])
	expect_lines(t, lines[:], expected, loc)
}

@(test)
only_workspace_files_with_the_name_have_to_be_read :: proc(t: ^testing.T) {
	expect_mentions(t, "heal", {"/work/game/ignored.odin inactive", "/work/game/player.odin", "/work/game/player_windows.odin inactive", "/work/main.odin"})
	expect_mentions(t, "amount", {"/work/game/player.odin"})
	expect_mentions(t, "größe", {"/work/main.odin"})
	expect_mentions(t, "hea", {})
	expect_mentions(t, "nowhere", {})
}

@(test)
no_name_in_a_large_file_is_ever_missed_and_few_are_mistaken :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := strings.builder_make()
	strings.write_string(&code, "package game\n\n")
	for i in 0 ..< 5_000 {
		fmt.sbprintf(&code, "name_%d :: %d\n", i, i)
	}
	indexed := start_index(t, strings.to_string(code))
	defer stop_index(indexed)
	mistaken := 0
	for i in 0 ..< 5_000 {
		testing.expect(t, len(index.files_mentioning(indexed.snapshot, fmt.tprintf("name_%d", i))) == 1)
		mistaken += len(index.files_mentioning(indexed.snapshot, fmt.tprintf("other_%d", i)))
	}
	testing.expectf(t, mistaken < 250, "%d of 5,000 names were mistaken", mistaken)
}

@(test)
unsaved_text_decides_whether_an_open_file_has_to_be_read :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, SOURCE)
	defer stop_index(indexed)
	expect_in_view :: proc(t: ^testing.T, view: ^snapshot.View, name: string, expected: []string, expected_complete: bool, loc := #caller_location) {
		files, is_complete := snapshot.files_mentioning(view, name)
		lines := make([dynamic]string)
		for file in files {
			append(&lines, file.path if file.is_active else strings.concatenate({file.path, " inactive"}))
		}
		slice.sort(lines[:])
		expect_lines(t, lines[:], expected, loc)
		testing.expect_value(t, is_complete, expected_complete, loc = loc)
	}
	open := []^syntax.File {
		syntax.create(&indexed.sources, at("/work/main.odin"), 2, "package main\n\nmain :: proc() { game.cure(5) }\n"),
		syntax.create(&indexed.sources, at("/work/new_windows.odin"), 1, "package main\n\nstart :: proc() { game.cure(5) }\n"),
	}
	defer for file in open {
		syntax.release(file)
	}
	store: files.Store
	files.init_store(&store, &indexed.sources)
	defer files.destroy_store(&store)
	root := files.create_root(&store)
	defer files.release(root)
	for file in open {
		opened := files.open_document(root, file)
		files.release(root)
		root = opened
	}
	view := snapshot.View{settings = &indexed.settings, index = indexed.snapshot, root = root}
	view.open_files = files.open_files(root, context.temp_allocator)
	expect_in_view(t, &view, "cure", {"/work/game/ignored.odin inactive", "/work/main.odin", "/work/new_windows.odin inactive"}, true)
	expect_in_view(t, &view, "heal", {"/work/game/ignored.odin inactive", "/work/game/player.odin", "/work/game/player_windows.odin inactive"}, true)
	view.index = nil
	expect_in_view(t, &view, "cure", {"/work/main.odin", "/work/new_windows.odin inactive"}, false)
}

@(test)
a_name_is_found_in_the_same_moment_as_it_is_typed :: proc(t: ^testing.T) {
	client := connect(t, "\n=== main.odin\npackage main\n=== other.odin\npackage main\n", service_options({indexing.SERVICE}, {{methods = index_methods.METHODS}}))
	defer testkit.disconnect(client)
	testkit.wait_for_index(client)
	testkit.open_document(client, "main.odin", "package main\n")
	testkit.open_document(client, "other.odin", "package main\n")
	missed := 0
	for i in 0 ..< 50 {
		name := fmt.tprintf("name_%d", i)
		testkit.change_document(client, "other.odin", fmt.tprintf("package main\n\nuse :: proc() {{ %s() }}\n", name))
		found, _ := testkit.request_result(client, "test/findMentions", index_methods.Text_Params{name}, []string)
		missed += 1 if len(found) == 0 else 0
	}
	testing.expectf(t, missed == 0, "%d of 50 names were missed", missed)
}

@(test)
a_file_that_was_not_read_may_contain_every_name :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "package main\n")
	defer stop_index(indexed)
	path, place := place_in_index("game/unread.odin")
	update := index.plan_update(&indexed.indexes, indexed.snapshot, {path}, {index.draft_unread(path, place)})
	defer index.release_update(update)
	next := index.apply_update(&indexed.indexes, indexed.snapshot, update)
	defer index.release(next)
	testing.expect_value(t, len(index.files_mentioning(next, "heal")), 1)
}
