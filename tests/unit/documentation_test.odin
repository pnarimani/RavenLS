package unit_tests

import "../../src/documentation"
import "../../src/lsp"
import "core:testing"

@(private = "file")
expect_markdown :: proc(t: ^testing.T, comment, expected: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	testing.expect_value(t, documentation.render(documentation.text_of_comments({comment}), lsp.MARKDOWN), expected, loc = loc)
}

@(private = "file")
expect_plain_text :: proc(t: ^testing.T, comment, expected: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	testing.expect_value(t, documentation.render(documentation.text_of_comments({comment}), lsp.PLAIN_TEXT), expected, loc = loc)
}

@(test)
comments_lose_their_markers_and_common_indentation :: proc(t: ^testing.T) {
	expect_plain_text(t, "// Heals the player.", "Heals the player.")
	expect_plain_text(t, "/* Heals the player. */", "Heals the player.")
	expect_plain_text(t, "/*\n\tHeals the player.\n\n\t\tindented\n*/", "Heals the player.\n\n\tindented")
	expect_plain_text(t, "/**\n * Heals the player.\n * Twice.\n */", "Heals the player.\nTwice.")
	expect_plain_text(t, "//////////////", "")
	expect_plain_text(t, "/*\n=======\nTitle\n=======\n*/", "Title")
}

@(test)
comments_on_following_lines_form_one_text :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	lines := documentation.text_of_comments({"// Heals:", "//  - the player", "//", "//  - the enemy"})
	testing.expect_value(t, lines, "Heals:\n - the player\n\n - the enemy")
}

@(test)
section_titles_of_the_core_library_stand_out :: proc(t: ^testing.T) {
	expect_markdown(t, `/*
Repeats a string.

Inputs:
- s: The string
- count: How often

Returns:
- res: The result
*/`, `Repeats a string.

**Inputs**
- s: The string
- count: How often

**Returns**
- res: The result`)
}

@(test)
indented_examples_become_code_blocks :: proc(t: ^testing.T) {
	expect_markdown(t, `/*
Repeats a string.

Example:

	import "core:strings"
	main :: proc() {
		strings.repeat("a", 2)
	}

Output:

	aa

Done.
*/`, "Repeats a string.\n\n**Example**\n```odin\nimport \"core:strings\"\nmain :: proc() {\n\tstrings.repeat(\"a\", 2)\n}\n```\n\n**Output**\n```text\naa\n```\n\nDone.")
}

@(test)
indented_tables_stay_aligned :: proc(t: ^testing.T) {
	expect_markdown(t, "/*\nGeneral:\n\t%v     any value\n\t%T     its type\n*/", "**General**\n```text\n%v     any value\n%T     its type\n```")
}

@(test)
continued_list_items_are_no_code :: proc(t: ^testing.T) {
	expect_markdown(t, "/*\n- s: The string\n    that is repeated\n- count\n*/", "- s: The string\n    that is repeated\n- count")
}

@(test)
code_that_is_already_fenced_stays_as_it_is :: proc(t: ^testing.T) {
	expect_markdown(t, "/*\nUse it:\n```\n\tx := <y\n```\n*/", "Use it:\n```\n\tx := <y\n```")
}

@(test)
angle_brackets_are_shown_outside_of_code :: proc(t: ^testing.T) {
	expect_markdown(t, "// Either <b> or `a<b`, a < b", "Either \\<b> or `a<b`, a \\< b")
}

@(test)
links_of_odin_become_links_of_markdown :: proc(t: ^testing.T) {
	expect_markdown(t, "// Bindings for [[ raylib ; https://www.raylib.com ]].", "Bindings for [raylib](https://www.raylib.com).")
	expect_markdown(t, "// See [[https://odin-lang.org]] and a[[1, 2]]", "See <https://odin-lang.org> and a[[1, 2]]")
}
