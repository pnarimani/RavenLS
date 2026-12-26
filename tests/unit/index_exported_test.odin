package unit_tests

import "../../src/index"
import "../../src/syntax"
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
	expect_exported(t, {name = "to_secret", from = at("/odin/core/strings/other.odin")}, {"core:strings to_secret"})
	expect_exported(t, {name = "to_file", from = at("/odin/core/strings/other.odin")}, {})
	expect_exported(t, {name = "to_file", from = at("/odin/core/strings/conversion.odin")}, {"core:strings to_file"})
}

@(private = "file")
names_of :: proc(declarations: []index.Declaration) -> []string {
	names := make([]string, len(declarations))
	for declaration, i in declarations {
		names[i] = declaration.name
	}
	return names
}

@(test)
a_package_in_a_root_sees_its_private_names :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	root :: `C:\` when ODIN_OS == .Windows else "/"
	indexed := start_index(t, "=== main.odin\npackage main\n")
	defer stop_index(indexed)
	file := syntax.create(&indexed.sources, root + "main.odin", 1, "package main\n\n@(private) hidden :: 1\n")
	defer syntax.release(file)
	segment := index.create_segment(&indexed.indexes, {index.draft_file(file, {directory = root, is_in_workspace = true}, &indexed.settings, context.temp_allocator)})
	snapshot := index.create(&indexed.indexes, {segment})
	defer index.release(snapshot)
	index.release_segment(segment)
	expect_lines(t, names_of(index.exported(snapshot, {name = "hidden", from = root + "other.odin"})), {"hidden"})
}

@(test)
names_that_need_no_import_can_be_left_out :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, `
=== base/builtin/builtin.odin
package builtin

length :: proc(array: any) -> int ---
=== base/runtime/runtime.odin
package runtime

@(builtin)
lengthen :: proc() {}
length_of :: proc() {}
`)
	defer stop_index(indexed)
	expect_lines(t, names_of(index.exported(indexed.snapshot, {name = "len", is_prefix = true})), {"length", "lengthen", "length_of"})
	expect_lines(t, names_of(index.exported(indexed.snapshot, {name = "len", is_prefix = true, leaves_out_builtin = true, limit = 1})), {"length_of"})
	testing.expect(t, .Builtin in index.exported(indexed.snapshot, {name = "length"})[0].flags)
}

@(test)
foreign_libraries_are_only_visible_where_the_compiler_sees_them :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, `
=== vendor/zip/zip.odin
package zip

foreign import here "system:z"
@(export)
foreign import shared "system:z"
=== vendor/zip/more.odin
package zip
=== main.odin
package main
`)
	defer stop_index(indexed)
	seen_from :: proc(indexed: ^Indexed, path: string) -> []string {
		return names_of(index.exported(indexed.snapshot, {is_prefix = true, from = at(path)}))
	}
	expect_lines(t, seen_from(indexed, "/odin/vendor/zip/zip.odin"), {"here", "shared"})
	expect_lines(t, seen_from(indexed, "/odin/vendor/zip/more.odin"), {"shared"})
	expect_lines(t, seen_from(indexed, "/work/main.odin"), {})
}

@(test)
intrinsics_are_indexed_although_no_build_contains_their_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := "\n=== base/intrinsics/intrinsics.odin\n#+build ignore\npackage intrinsics\n\ntrap :: proc() -> ! ---\n=== core/other/other.odin\n#+build ignore\npackage other\n\nignored :: 1\n"
	indexed := start_index(t, source)
	defer stop_index(indexed)
	expect_lines(t, names_of(index.exported(indexed.snapshot, {is_prefix = true, leaves_out_builtin = true})), {"trap"})
	found, _ := index.find_package(indexed.snapshot, at("/odin/base/intrinsics"))
	testing.expect(t, found.is_for_target)
}

@(test)
a_limit_keeps_names_of_the_workspace_before_shorter_ones :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "\n=== main.odin\npackage main\n=== core/fmt/fmt.odin\npackage fmt\n\nput :: 1\nputs :: 1\n")
	defer stop_index(indexed)
	change_in_index(indexed, "main.odin", "package main\n\nput_everything :: 1\n")
	found := index.exported(indexed.snapshot, {name = "pu", is_prefix = true, limit = 1})
	testing.expect_value(t, len(found), 1)
	testing.expect_value(t, found[0].name, "put_everything")
}
