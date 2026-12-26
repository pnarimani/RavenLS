package unit_tests

import "../../src/index"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
PROJECT :: `
=== co/internal.odin
#+private
package co

@(tag="pauses")
pause :: proc() {}
=== co/co.odin
package co

wait :: proc() { pause() }
=== game/game.odin
package game

import "../co"

@(tag="slow")
run :: proc() {}
=== core/fmt/fmt.odin
package fmt
`

@(private = "file")
expect_pausing :: proc(t: ^testing.T, indexed: ^Indexed, expected: []string, loc := #caller_location) {
	found := index.pausing_packages(indexed.snapshot, context.temp_allocator)
	for &directory in found {
		directory = strings.trim_left(strings.trim_prefix(directory, at(WORKSPACE)), `\/`)
	}
	slice.sort(found)
	expect_lines(t, found, expected, loc)
}

@(test)
a_package_pauses_when_one_of_its_procedures_is_tagged :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, PROJECT)
	defer stop_index(indexed)
	expect_pausing(t, indexed, {"co"})
}

@(test)
pausing_packages_follow_unsaved_edits :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, PROJECT)
	defer stop_index(indexed)
	change_in_index(indexed, "game/game.odin", "package game\n\n@(private, tag=\"pauses\")\nyield :: proc() {}\n")
	expect_pausing(t, indexed, {"co", "game"})
	change_in_index(indexed, "co/co.odin", "package co\n")
	expect_pausing(t, indexed, {"co", "game"})
	change_in_index(indexed, "co/internal.odin", "package co\n\npause :: proc() {}\n")
	expect_pausing(t, indexed, {"game"})
}

@(test)
a_tag_in_half_typed_code_does_not_matter :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "=== game/game.odin\npackage game\n\n@(tag=)\nrun :: proc() {}\n\n@(tag=\"pauses\"\n")
	defer stop_index(indexed)
	expect_pausing(t, indexed, {})
}
