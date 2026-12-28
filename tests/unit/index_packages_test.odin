package unit_tests

import "../../src/index"
import "../../src/syntax"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
LIBRARIES :: `
=== main.odin
package main
=== game/player.odin
package game
=== game/enemy.odin
package game
=== core/encoding/json/json.odin
package json
=== core/encoding/xml/xml.odin
package encoding_xml
=== core/encoding/encoding.odin
#+build windows
package encoding
=== vendor/raylib/raylib.odin
package raylib
`

@(private = "file")
expect_packages :: proc(t: ^testing.T, prefix: string, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, LIBRARIES, loc = loc)
	defer stop_index(indexed)
	lines := make([dynamic]string)
	for found in index.packages(indexed.snapshot, prefix) {
		append(&lines, fmt.tprintf("%s %s %s", found.name, found.import_path, found.directory))
	}
	expect_lines(t, lines[:], expected, loc)
}

@(test)
packages_are_found_by_the_start_of_their_path :: proc(t: ^testing.T) {
	expect_packages(t, "core:enc", {
		"encoding core:encoding /odin/core/encoding",
		"json core:encoding/json /odin/core/encoding/json",
		"encoding_xml core:encoding/xml /odin/core/encoding/xml",
	})
	expect_packages(t, "core:encoding/j", {"json core:encoding/json /odin/core/encoding/json"})
	expect_packages(t, "vendor:", {"raylib vendor:raylib /odin/vendor/raylib"})
}

@(test)
packages_are_found_by_the_start_of_their_name :: proc(t: ^testing.T) {
	expect_packages(t, "JS", {"json core:encoding/json /odin/core/encoding/json"})
	expect_packages(t, "xm", {"encoding_xml core:encoding/xml /odin/core/encoding/xml"})
	expect_packages(t, "ga", {"game  /work/game"})
	expect_packages(t, "nowhere", {})
}

@(test)
no_prefix_lists_every_package_with_the_workspace_first :: proc(t: ^testing.T) {
	expect_packages(t, "", {
		"main  /work",
		"game  /work/game",
		"encoding core:encoding /odin/core/encoding",
		"json core:encoding/json /odin/core/encoding/json",
		"encoding_xml core:encoding/xml /odin/core/encoding/xml",
		"raylib vendor:raylib /odin/vendor/raylib",
	})
}

@(test)
one_package_is_found_by_its_directory :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, LIBRARIES)
	defer stop_index(indexed)
	found, is_known := index.find_package(indexed.snapshot, at("/odin/core/encoding/json"))
	testing.expect(t, is_known)
	testing.expect_value(t, found.import_path, "core:encoding/json")
	_, is_known = index.find_package(indexed.snapshot, at("/odin/core/nothing"))
	testing.expect(t, !is_known)
}

@(test)
a_package_tells_the_name_that_an_import_gets :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "package main\n")
	defer stop_index(indexed)
	cases := []struct {place: index.Place, expected: string}{
		{{directory = "/odin/core/encoding/json", import_path = "core:encoding/json"}, "json"},
		{{directory = "/odin/vendor/raylib", import_path = "vendor:raylib"}, "raylib"},
		{{directory = "/libs/engine", import_path = "mine:."}, "engine"},
		{{directory = "/libs/real", import_path = "mine:linked"}, "linked"},
		{{directory = "/work/game", is_in_workspace = true}, "game"},
		{{directory = "/libs/my-lib", import_path = "mine:my-lib"}, ""},
		{{directory = "/libs/9lives", import_path = "mine:9lives"}, ""},
	}
	for c in cases {
		file := syntax.create(&indexed.sources, fmt.tprintf("%s/code.odin", c.place.directory), 1, "package other_name\n\nvalue :: 1\n")
		defer syntax.release(file)
		segment := index.create_segment(&indexed.indexes, {index.draft_file(file, c.place, &indexed.settings)})
		defer index.release_segment(segment)
		snapshot := index.create(&indexed.indexes, {segment})
		defer index.release(snapshot)
		found, _ := index.find_package(snapshot, c.place.directory)
		testing.expect_value(t, found.import_name, c.expected)
	}
}

@(test)
a_package_without_files_for_the_target_is_marked :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "\n=== core/sys/windows/a_windows.odin\npackage windows\n=== core/sys/both/a_windows.odin\npackage both\n=== core/sys/both/b_linux.odin\npackage both\n\nvalue :: 1\n")
	defer stop_index(indexed)
	expect_support :: proc(t: ^testing.T, indexed: ^Indexed, name: string, expected: bool, loc := #caller_location) {
		listed := index.packages(indexed.snapshot, name)
		testing.expect_value(t, len(listed), 1, loc = loc)
		testing.expect_value(t, listed[0].is_for_target, expected, loc = loc)
		found, _ := index.find_package(indexed.snapshot, listed[0].directory)
		testing.expect_value(t, found.is_for_target, expected, loc = loc)
	}
	expect_support(t, indexed, "windows", false)
	expect_support(t, indexed, "both", true)
	testing.expect(t, index.exported(indexed.snapshot, {name = "value"})[0].pkg.is_for_target)
	change_in_index(indexed, "core/sys/both/b_linux.odin", nil)
	expect_support(t, indexed, "both", false)
}

@(test)
a_file_without_a_package_name_borrows_it_from_the_others :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "\n=== game/broken.odin\nheal ::\n=== game/player.odin\npackage game\n")
	defer stop_index(indexed)
	found := index.packages(indexed.snapshot, "game")
	testing.expect_value(t, len(found), 1)
	testing.expect_value(t, found[0].name, "game")
}

@(test)
a_package_renamed_in_every_file_keeps_no_old_name :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "\n=== main.odin\npackage game\n\nimport \"shapes\"\n=== shapes/a.odin\npackage old\n=== shapes/b.odin\npackage old\n")
	defer stop_index(indexed)
	change_in_index(indexed, "shapes/a.odin", "package new\n")
	change_in_index(indexed, "shapes/b.odin", "package new\n")

	names := make([dynamic]string)
	for found in index.imported_packages(indexed.snapshot, {at(WORKSPACE)}) {
		if found.directory == at(fmt.tprintf("%s/shapes", WORKSPACE)) && !slice.contains(names[:], found.name) {
			append(&names, found.name)
		}
	}

	testing.expectf(t, len(names) == 1 && names[0] == "new", "got %v", names)
}

@(test)
tables_carried_over_changes_match_tables_built_anew :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	BEFORE :: "\n=== main.odin\npackage game\n\nimport \"shapes\"\n=== shapes/a.odin\npackage shapes\n\nimport \"../deep\"\n=== shapes/b.odin\npackage shapes\n=== deep/d.odin\npackage deep\n=== gone/g.odin\npackage gone\n"
	AFTER :: "\n=== main.odin\npackage game\n\nimport \"sounds\"\n=== shapes/a.odin\npackage shapes\n=== shapes/b.odin\npackage shapes\n\nimport \"../deep\"\n=== deep/d.odin\npackage deep\n\nimport \"../sounds\"\n=== sounds/s.odin\npackage sounds\n"
	changed := start_index(t, BEFORE)
	defer stop_index(changed)
	index.prepare(changed.snapshot)
	change_in_index(changed, "sounds/s.odin", "package sounds\n")
	change_in_index(changed, "gone/g.odin", nil)
	change_in_index(changed, "shapes/a.odin", "package shapes\n")
	change_in_index(changed, "shapes/b.odin", "package shapes\n\nimport \"../deep\"\n")
	change_in_index(changed, "deep/d.odin", "package deep\n\nimport \"../sounds\"\n")
	change_in_index(changed, "main.odin", "package game\n\nimport \"sounds\"\n")
	fresh := start_index(t, AFTER)
	defer stop_index(fresh)

	described :: proc(snapshot: ^index.Snapshot) -> string {
		lines := make([dynamic]string)
		for found in index.packages(snapshot, "") {
			latest, _ := index.find_package(snapshot, found.directory)
			reached := make([dynamic]string)
			for other in index.imported_packages(snapshot, {found.directory}) {
				if !slice.contains(reached[:], other.name) {
					append(&reached, other.name)
				}
			}
			slice.sort(reached[:])
			append(&lines, fmt.tprintf("%s %s %s %d %v", found.directory, found.name, latest.name, index.source_length(snapshot, found.directory), reached[:]))
		}
		return strings.join(lines[:], "\n")
	}
	testing.expect_value(t, described(changed.snapshot), described(fresh.snapshot))
}
