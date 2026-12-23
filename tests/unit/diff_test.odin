package unit_tests

import "../testkit"
import "core:testing"

@(test)
a_source_without_headers_is_one_main_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(`
package game

score<|> := 1
`)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, len(files), 1)
	testing.expect_value(t, files[0].path, "main.odin")
	testing.expect_value(t, files[0].source.text, "package game\n\nscore := 1\n")
	testing.expect_value(t, files[0].source.text[files[0].source.cursor.?:], " := 1\n")
}

@(test)
headers_start_new_files :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(`
=== game/player.odin
package game
=== main.odin
package main
`)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, len(files), 2)
	testing.expect_value(t, files[0].path, "game/player.odin")
	testing.expect_value(t, files[0].source.text, "package game\n")
	testing.expect_value(t, files[1].path, "main.odin")
	testing.expect_value(t, files[1].source.text, "package main\n")
}

@(test)
a_diff_yields_the_code_before_and_after :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	change, problem := testkit.parse_diff(`
 package game

-he<|>al :: proc() {}
+restore :: proc() {}
`)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, change.before[0].source.text, "package game\n\nheal :: proc() {}\n")
	testing.expect_value(t, change.before[0].source.text[change.before[0].source.cursor.?:], "al :: proc() {}\n")
	testing.expect_value(t, change.after[0].source.text, "package game\n\nrestore :: proc() {}\n")
}

@(test)
a_cursor_on_an_unchanged_line_is_removed_from_both_sides :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	change, problem := testkit.parse_diff(`
+#+feature using-stmt
 package ga<|>me
`)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, change.before[0].source.text, "package game\n")
	testing.expect_value(t, change.after[0].source.text, "#+feature using-stmt\npackage game\n")
}

@(test)
a_file_with_only_added_lines_did_not_exist_before :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	change, problem := testkit.parse_diff(`
=== main.odin
 package main
=== extra.odin
+package main
`)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, len(change.before), 1)
	testing.expect_value(t, len(change.after), 2)
}

@(test)
a_line_without_a_diff_prefix_is_reported :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	_, problem := testkit.parse_diff("\n package game\nscore := 1\n")
	testing.expect_value(t, problem, `diff line "score := 1" starts with neither ' ', '-' nor '+'`)
}

@(test)
rendering_a_change_restores_the_diff :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	diffs := []string{
		`
 package game

-he<|>al :: proc() {}
+restore :: proc() {}

 main :: proc() {}
`,
		`
=== game/player.odin
 package game

-<sel|heal|> :: proc() {}
+restore :: proc() {}
=== main.odin
 package main
`,
	}
	for diff in diffs {
		change, problem := testkit.parse_diff(diff)
		testing.expect_value(t, problem, "")
		testing.expect_value(t, testkit.render_diff(change.before, change.after), diff[1:])
	}
}
