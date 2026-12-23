package unit_tests

import "../../src/cancellation"
import "../../src/index"
import "core:strings"
import "core:testing"

@(private = "file")
expect_found :: proc(t: ^testing.T, source: string, query: index.Search_Query, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, source, loc = loc)
	defer stop_index(indexed)
	lines := make([dynamic]string)
	for found in index.search(indexed.snapshot, query) {
		append(&lines, found.name if found.pkg.is_in_workspace else strings.concatenate({found.pkg.name, ".", found.name}))
	}
	expect_lines(t, lines[:], expected, loc)
}

@(test)
search_finds_letters_in_order_and_nothing_else :: proc(t: ^testing.T) {
	source := "package game\n\nread_entire_file :: 1\nreader :: 1\nfile_reader :: 1\nwrite :: 1\n"
	expect_found(t, source, {text = "ref"}, {"read_entire_file"})
	expect_found(t, source, {text = "xyz"}, {})
	expect_found(t, source, {text = "readers"}, {})
}

@(test)
better_matches_come_first :: proc(t: ^testing.T) {
	source := `
package game

undraw :: 1
draw_player :: 1
Draw :: 1
draw :: 1
drain_water :: 1
draw_all :: 1
`
	expect_found(t, source, {text = "draw"}, {"draw", "Draw", "draw_all", "draw_player", "undraw", "drain_water"})
	expect_found(t, source, {text = "Draw", limit = 1}, {"Draw"})
	expect_found(t, source, {text = "dp"}, {"draw_player"})
}

@(test)
starts_of_words_beat_letters_inside_them :: proc(t: ^testing.T) {
	expect_found(t, "package game\n\nautumn_leaf :: 1\nupdate_transform :: 1\nUserToken :: 1\n", {text = "ut"}, {"UserToken", "update_transform", "autumn_leaf"})
}

@(private = "file")
LIBRARIES :: `
=== main.odin
package main

split_screen :: 1
@(private) split_secret :: 1
=== core/strings/strings.odin
package strings

split :: 1
@(private) split_state :: 1
=== core/bytes/bytes.odin
package bytes

split :: 1
`

@(test)
equal_matches_put_the_workspace_first :: proc(t: ^testing.T) {
	source := "\n=== core/a/a.odin\npackage a\n\nheal :: 1\n=== main.odin\npackage main\n\nheal :: 1\n"
	expect_found(t, source, {text = "heal"}, {"heal", "a.heal"})
}

@(test)
a_search_can_be_narrowed :: proc(t: ^testing.T) {
	expect_found(t, LIBRARIES, {text = "split", is_only_in_workspace = true}, {"split_screen", "split_secret"})
	expect_found(t, LIBRARIES, {text = "split", leaves_out_private = true}, {"bytes.split", "strings.split", "split_screen"})
	expect_found(t, LIBRARIES, {text = "str.spl"}, {"strings.split", "strings.split_state"})
	expect_found(t, LIBRARIES, {text = "split", limit = 1}, {"bytes.split"})
}

@(test)
a_search_can_ask_for_kinds_and_leave_out_flags :: proc(t: ^testing.T) {
	source := "\npackage main\n\nHealer :: struct {}\nheal :: proc() {}\n@(test)\nheal_test :: proc() {}\n"
	expect_found(t, source, {text = "heal"}, {"heal", "heal_test", "Healer"})
	expect_found(t, source, {text = "heal", kinds = {.Struct}}, {"Healer"})
	expect_found(t, source, {text = "heal", leaves_out = {.Test}}, {"heal", "Healer"})
	expect_found(t, source, {text = "heal", limit = 1, kinds = {.Struct}}, {"Healer"})
}

@(test)
an_empty_search_lists_the_workspace :: proc(t: ^testing.T) {
	expect_found(t, LIBRARIES, {text = ""}, {"split_screen", "split_secret"})
}

@(test)
a_cancelled_search_finds_nothing :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, LIBRARIES)
	defer stop_index(indexed)
	token: cancellation.Token
	cancellation.cancel(&token)
	testing.expect_value(t, len(index.search(indexed.snapshot, {text = "split"}, &token)), 0)
}

@(test)
a_package_is_searched_by_the_name_that_code_uses :: proc(t: ^testing.T) {
	source := "\n=== core/encoding/json/json.odin\npackage encoding_json\n\nunmarshal :: 1\n=== core/encoding/xml/xml.odin\npackage encoding_xml\n\nunmarshal :: 1\n"
	expect_found(t, source, {text = "json.unmarshal"}, {"encoding_json.unmarshal"})
	expect_found(t, source, {text = "encoding_xml.unm"}, {"encoding_xml.unmarshal"})
	expect_found(t, source, {text = "core:encoding/json.unm"}, {"encoding_json.unmarshal"})
	expect_found(t, source, {text = "yaml.unm"}, {})
}

@(test)
long_names_are_found_by_everything_they_contain :: proc(t: ^testing.T) {
	name := strings.repeat("very_long_", 9, context.temp_allocator)
	source := strings.concatenate({"package game\n\n", name, "name :: 1\nshort :: 1\n"}, context.temp_allocator)
	whole := strings.concatenate({name, "name"}, context.temp_allocator)
	expect_found(t, source, {text = whole}, {whole})
	expect_found(t, source, {text = whole[4:]}, {whole})
}

@(test)
a_limit_leaves_room_for_names_with_many_word_starts :: proc(t: ^testing.T) {
	expect_found(t, "package game\n\na1bbc :: 1\na_b_c :: 1\n", {text = "abc", limit = 1}, {"a_b_c"})
}
