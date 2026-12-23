package unit_tests

import "../../src/sema"
import "../../src/snapshot"
import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
expect_occurrences :: proc(t: ^testing.T, code, word: string, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory({{path = "main.odin", source = {text = code}}})
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)
	file := snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, "main.odin"))
	found := make([dynamic]string)
	for occurrence in sema.occurrences_of(&resolver.session, file, word) {
		line_end := strings.index_byte(file.text[occurrence.start:], '\n')
		text := file.text[occurrence.start:][:line_end]
		symbol := occurrence.symbol.name if occurrence.symbol != nil else "nothing"
		written := occurrence.written.name if occurrence.written != nil else "nothing"
		append(&found, fmt.aprintf("%s: %s, written %s", text, symbol, written))
	}
	testing.expect_value(t, strings.join(found[:], "\n"), strings.join(expected, "\n"), loc = loc)
}

@(test)
an_occurrence_knows_the_group_that_was_written_and_the_member_that_is_called :: proc(t: ^testing.T) {
	expect_occurrences(t, `package game

area_circle :: proc(radius: f32) {}
area_rect :: proc(width, height: int) {}
area :: proc{area_circle, area_rect}

main :: proc() {
	area(2, 3)
	(area)(2.5)
	area("a")
	// area
	_ = "area"
	other := area
}
`, "area", {"area :: proc{area_circle, area_rect}: area, written area", "area(2, 3): area_rect, written area", "area)(2.5): area_circle, written area", `area("a"): area, written area`, "area: area, written area"})
}

@(test)
occurrences_are_whole_words_in_code :: proc(t: ^testing.T) {
	expect_occurrences(t, `package game

import text "core:strings"

hp: int
hp_max: int

main :: proc() {
	hp += hp_max
	missing.hp = 1
	text.trim("hp", "text")
}
`, "hp", {"hp: int: hp, written hp", "hp += hp_max: hp, written hp", "hp = 1: nothing, written nothing"})
}
