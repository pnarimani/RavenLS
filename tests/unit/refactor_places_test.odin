package unit_tests

import "core:testing"

@(test)
inline_variable_keeps_a_loaded_file_in_its_folder :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, "Inline constant", "reads relative to the folder", `
=== game/data.odin
package game

DA<|>TA :: #load("hello.txt", string)
=== other/use.odin
package other

import "../game"

run :: proc() -> string {
	return game.DATA
}
`, is_indexed = true)
}
