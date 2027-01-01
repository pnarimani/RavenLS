package unit_tests

import "../../src/check"
import "../../src/workspace"
import "../testkit"
import "core:testing"

@(private = "file")
expect_project :: proc(t: ^testing.T, directory, path, expected: string, current := "", loc := #caller_location) {
	context.allocator = context.temp_allocator
	project := check.project_of(workspace.canonical_path(testkit.path_in(directory, path)), workspace.canonical_path(testkit.path_in(directory, current)))
	testing.expect_value(t, project, workspace.canonical_path(testkit.path_in(directory, expected)), loc = loc)
}

@(test)
the_project_of_a_check_is_the_closest_folder_with_settings_or_a_repository :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(`
=== .git/HEAD
=== main.odin
package main
=== configured/ravenls.json5
{}
=== configured/inner/.git
gitdir: elsewhere
=== configured/inner/deep/deep.odin
package deep
=== tools/tools.odin
package tools
`)
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	expect_project(t, directory, "", "")
	expect_project(t, directory, "main.odin", "")
	expect_project(t, directory, "tools", "")
	expect_project(t, directory, "tools/tools.odin", "")
	expect_project(t, directory, "configured", "configured")
	expect_project(t, directory, "configured/inner/deep/deep.odin", "configured")
}

@(test)
without_settings_or_a_repository_the_current_folder_is_the_project :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(`
=== game/game.odin
package game
=== menu/menu.odin
package menu
`)
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	expect_project(t, directory, "", "")
	expect_project(t, directory, "game", "")
	expect_project(t, directory, "game/game.odin", "")
	expect_project(t, directory, "game", "game", current = "game")
	expect_project(t, directory, "menu/menu.odin", "menu", current = "game")
}
