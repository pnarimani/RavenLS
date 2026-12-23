package unit_tests

import "../../src/index"
import "core:fmt"
import "core:testing"

@(private = "file")
LIBRARIES :: `
=== main.odin
package main

to_do :: 1
@(private) to_hide :: 1
main :: proc() {}
=== game/player.odin
package game

to_upper :: proc(name: string) -> string { return name }
=== core/strings/conversion.odin
package strings

to_upper :: proc(text: string) -> string { return text }
To_Title :: struct {}
to_lower :: proc(text: string) -> string { return text }
@(private) to_secret :: proc() {}
@(private = "file") to_file :: proc() {}
total :: 1
=== core/unicode/letters.odin
package unicode

to_upper :: proc(letter: rune) -> rune { return letter }
`

@(private = "file")
expect_exported :: proc(t: ^testing.T, query: index.Name_Query, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, LIBRARIES, loc = loc)
	defer stop_index(indexed)
	lines := make([dynamic]string)
	for found in index.exported(indexed.snapshot, query) {
		append(&lines, fmt.tprintf("%s %s", found.pkg.import_path if found.pkg.import_path != "" else found.pkg.directory, found.name))
	}
	expect_lines(t, lines[:], expected, loc)
}

@(test)
an_exported_name_is_found_in_every_package_that_has_it :: proc(t: ^testing.T) {
	expect_exported(t, {name = "to_upper"}, {"/work/game to_upper", "core:strings to_upper", "core:unicode to_upper"})
	expect_exported(t, {name = "To_Upper"}, {})
	expect_exported(t, {name = "to_secret"}, {})
	expect_exported(t, {name = "nowhere"}, {})
}

@(test)
a_prefix_finds_names_in_any_case_and_leaves_out_private_ones :: proc(t: ^testing.T) {
	expect_exported(t, {name = "to_", is_prefix = true}, {
		"/work to_do",
		"/work/game to_upper",
		"core:strings to_lower",
		"core:strings To_Title",
		"core:strings to_upper",
		"core:unicode to_upper",
	})
	expect_exported(t, {name = "TO_U", is_prefix = true, limit = 2}, {"/work/game to_upper", "core:strings to_upper"})
}

@(test)
the_own_package_sees_its_private_names :: proc(t: ^testing.T) {
	expect_exported(t, {name = "to_secret", from = "/odin/core/strings/other.odin"}, {"core:strings to_secret"})
	expect_exported(t, {name = "to_file", from = "/odin/core/strings/other.odin"}, {})
	expect_exported(t, {name = "to_file", from = "/odin/core/strings/conversion.odin"}, {"core:strings to_file"})
}
