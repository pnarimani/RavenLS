package unit_tests

import "../../src/index"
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
