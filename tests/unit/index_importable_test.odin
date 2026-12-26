package unit_tests

import "../../src/cancellation"
import "../../src/index"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
Search :: struct {
	text:     string,
	from:     string,
	limit:    int,
	kinds:    bit_set[index.Kind;u16],
	imported: []string,
}

@(private = "file")
expect_importable :: proc(t: ^testing.T, source: string, search: Search, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, source, loc = loc)
	defer stop_index(indexed)
	from := at(strings.concatenate({WORKSPACE, "/", search.from if search.from != "" else "game"}))
	imported := make([dynamic]string)
	for path in search.imported {
		_, place := place_in_index(path)
		append(&imported, place.directory)
	}
	query := index.Importable_Query {
		text      = search.text,
		limit     = search.limit,
		kinds     = search.kinds,
		importers = index.importers_of(indexed.snapshot, from),
		imported  = imported[:],
	}
	lines := make([dynamic]string)
	for found in index.search_importable(indexed.snapshot, query) {
		append(&lines, strings.concatenate({found.pkg.name, ".", found.name}))
	}
	expect_lines(t, lines[:], expected, loc)
}

@(private = "file")
LIBRARIES :: `
=== game/game.odin
package game

split_own :: proc() {}
=== tools/tools.odin
package tools

import "../game"

split_tool :: proc() {}
=== app/main.odin
package main

split_app :: proc() {}
=== core/strings/strings.odin
package strings

split :: proc() {}
split_lines :: proc() {}
Splitter :: struct {}
can_split :: proc() {}
unsplit :: proc() {}
@(private) split_state :: proc() {}
@(test) split_test :: proc(t: rawptr) {}
=== core/bytes/bytes.odin
package bytes

split :: proc() {}
`

@(test)
only_names_that_an_import_makes_usable_are_found :: proc(t: ^testing.T) {
	expect_importable(t, LIBRARIES, {text = "split"}, {"bytes.split", "strings.split", "strings.split_lines", "strings.Splitter", "strings.can_split"})
	expect_importable(t, LIBRARIES, {text = "split", kinds = {.Struct}}, {"strings.Splitter"})
	expect_importable(t, LIBRARIES, {text = "split", from = "other", limit = 1}, {"bytes.split"})
	expect_importable(t, LIBRARIES, {text = "split_t", from = "other"}, {"tools.split_tool"})
	expect_importable(t, LIBRARIES, {text = "split", limit = 1, imported = {"core/strings/a.odin"}}, {"strings.split"})
	expect_importable(t, LIBRARIES, {text = "xyz"}, {})
}

@(test)
letters_must_begin_words_or_continue_them :: proc(t: ^testing.T) {
	source := `
=== core/text/text.odin
package text

read_entire_file :: proc() {}
readEntire :: proc() {}
bread_entire :: proc() {}
RED :: 1
r_e :: 1
HINT_AUTO_UPDATE :: 1
to_upper :: proc() {}
`
	expect_importable(t, source, {text = "ref"}, {"text.read_entire_file"})
	expect_importable(t, source, {text = "ree"}, {"text.readEntire", "text.read_entire_file"})
	expect_importable(t, source, {text = "to_up"}, {"text.to_upper"})
	expect_importable(t, source, {text = "tu"}, {"text.to_upper"})
	expect_importable(t, source, {text = "TOU"}, {"text.to_upper"})
	expect_importable(t, source, {text = "ed"}, {})
}

@(test)
folders_that_few_import_come_last :: proc(t: ^testing.T) {
	source := `
=== core/a/_platform/a.odin
package platform

open :: proc() {}
=== core/a/tests/a.odin
package tests

open :: proc() {}
=== core/z/z.odin
package z

open :: proc() {}
open_file :: proc() {}
`
	expect_importable(t, source, {text = "open"}, {"z.open", "z.open_file", "platform.open", "tests.open"})
	expect_importable(t, source, {text = "open", limit = 1}, {"z.open"})
}

@(test)
names_that_cannot_be_imported_take_no_place_of_others :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := strings.builder_make()
	strings.write_string(&source, LIBRARIES)
	for folder in ([]string{"game", "tools"}) {
		fmt.sbprintf(&source, "=== %s/more.odin\npackage %s\n\n", folder, folder)
		for i in 0 ..< 50 {
			fmt.sbprintf(&source, "split_%d :: 1\n", i)
		}
	}
	expect_importable(t, strings.to_string(source), {text = "split", limit = 5}, {"bytes.split", "strings.split", "strings.split_lines", "strings.Splitter", "strings.can_split"})
}

@(test)
a_cancelled_search_offers_nothing_to_import :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, LIBRARIES)
	defer stop_index(indexed)
	token: cancellation.Token
	cancellation.cancel(&token)
	testing.expect_value(t, len(index.search_importable(indexed.snapshot, {text = "split"}, &token)), 0)
}

@(test)
a_limit_keeps_the_best_of_all :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := strings.builder_make()
	strings.write_string(&source, LIBRARIES)
	words := []string{"split", "Line", "end", "State", "s", "last_e"}
	for folder in ([]string{"lines", "tests", "ends"}) {
		fmt.sbprintf(&source, "=== core/%s/%s.odin\npackage %s\n\n", folder, folder, folder)
		for first in words {
			for second in words {
				fmt.sbprintf(&source, "%s_%s :: 1\n%s%s :: 1\n", first, second, second, first)
			}
		}
	}
	indexed := start_index(t, strings.to_string(source))
	defer stop_index(indexed)
	for text in ([]string{"s", "l", "sp", "se", "ls", "split", "ends", "lend", "stl", "Sta"}) {
		all := index.search_importable(indexed.snapshot, {text = text})
		testing.expectf(t, len(all) > 0, "nothing begins with %s", text)
		for limit in 1 ..= len(all) {
			some := index.search_importable(indexed.snapshot, {text = text, limit = limit})
			if !testing.expect_value(t, len(some), limit) {
				return
			}
			for found, i in some {
				if !testing.expectf(t, found.name == all[i].name && found.path == all[i].path, "%s with a limit of %d: %s instead of %s at %d", text, limit, found.name, all[i].name, i) {
					return
				}
			}
		}
	}
}
