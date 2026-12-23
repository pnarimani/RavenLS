package unit_tests

import "../../src/index"
import "../../src/workspace"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
PROJECT :: `
=== game/game.odin
package game

run :: proc() {}
=== mid/mid.odin
package mid

import "../game"
=== far/far.odin
package far

import "core:fmt"
import m "../mid"
=== game/parts/parts.odin
package parts

import up ".."
=== tools/tools.odin
package tools

import engine "eng:."
=== tools/windows.odin
#+build windows
package tools

import "../other"
=== other/other.odin
package other
=== core/fmt/fmt.odin
package fmt
`

@(private = "file")
expect_importers :: proc(t: ^testing.T, indexed: ^Indexed, folder: string, expected: []string, loc := #caller_location) {
	_, place := place_in_index(folder)
	importers := index.importers_of(indexed.snapshot, place.directory, context.temp_allocator)
	found := make([dynamic]string, context.temp_allocator)
	for name in ([]string{"far", "game", "game/parts", "mid", "other", "tools", "core/fmt"}) {
		_, candidate := place_in_index(strings.concatenate({name, "/a.odin"}, context.temp_allocator))
		if index.is_importer(importers, candidate.directory) {
			append(&found, name)
		}
	}
	expect_lines(t, found[:], expected, loc)
}

@(private = "file")
start_project :: proc(t: ^testing.T) -> ^Indexed {
	context.allocator = context.temp_allocator
	settings := index_settings()
	collections := slice.to_dynamic(settings.collections, context.temp_allocator)
	append(&collections, workspace.Collection{"eng", strings.concatenate({WORKSPACE, "/game"}, context.temp_allocator)})
	settings.collections = collections[:]
	return start_index(t, PROJECT, settings)
}

@(test)
everything_that_reaches_a_package_imports_it :: proc(t: ^testing.T) {
	indexed := start_project(t)
	defer stop_index(indexed)
	expect_importers(t, indexed, "game/a.odin", {"far", "game", "game/parts", "mid", "tools"})
	expect_importers(t, indexed, "mid/a.odin", {"far", "mid"})
	expect_importers(t, indexed, "far/a.odin", {"far"})
	expect_importers(t, indexed, "other/a.odin", {"other"})
}

@(test)
importers_follow_unsaved_edits :: proc(t: ^testing.T) {
	indexed := start_project(t)
	defer stop_index(indexed)
	change_in_index(indexed, "mid/mid.odin", "package mid\n")
	expect_importers(t, indexed, "game/a.odin", {"game", "game/parts", "tools"})
	change_in_index(indexed, "other/other.odin", "package other\n\nimport \"../far\"\n")
	change_in_index(indexed, "far/far.odin", "package far\n\nimport \"../game\"\n")
	change_in_index(indexed, "tools/tools.odin", nil)
	expect_importers(t, indexed, "game/a.odin", {"far", "game", "game/parts", "other"})
}

@(test)
packages_that_import_each_other_are_found_once :: proc(t: ^testing.T) {
	indexed := start_project(t)
	defer stop_index(indexed)
	change_in_index(indexed, "game/game.odin", "package game\n\nimport \"../far\"\n")
	expect_importers(t, indexed, "game/a.odin", {"far", "game", "game/parts", "mid", "tools"})
}
