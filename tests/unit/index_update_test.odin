package unit_tests

import "../../src/arenas"
import "../../src/index"
import "core:fmt"
import "core:math/rand"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
SOURCE :: `
=== main.odin
package main

start :: 1
=== game/player.odin
package game

heal :: proc(amount: int) {}
Player :: struct { using body: Body }
Body :: struct {}
=== game/enemy.odin
package game

attack :: proc(body: ^Body) {}
all :: proc{heal, attack}
=== core/fmt/fmt.odin
package fmt

print :: proc(value: any) {}
`

@(private = "file")
contents :: proc(snapshot: ^index.Snapshot) -> []string {
	lines := make([dynamic]string)
	for found in index.exported(snapshot, {is_prefix = true}) {
		append(&lines, fmt.tprintf("%s %s", found.path, describe(found)))
	}
	for found in index.packages(snapshot, "") {
		append(&lines, fmt.tprintf("package %v", found))
	}
	for type in ([]string{`"/work/game".Player`, "int"}) {
		for found in index.procedures_accepting(snapshot, {type = type}) {
			append(&lines, fmt.tprintf("%s takes %s %v %v %s", found.name, native_text(type), found.fit, found.adjustment, found.accepts))
		}
	}
	for name in ([]string{"heal", "Body", "start"}) {
		mentions := index.files_mentioning(snapshot, name)
		slice.sort_by(mentions, proc(a, b: index.Indexed_File) -> bool {
			return a.path < b.path
		})
		append(&lines, fmt.tprintf("%s in %v", name, mentions))
	}
	importers := index.importers_of(snapshot, at("/work/game"))
	for pkg in index.packages(snapshot, "") {
		append(&lines, fmt.tprintf("%s reaches game: %v", pkg.directory, index.is_importer(importers, pkg.directory)))
	}
	return lines[:]
}

@(test)
an_edit_changes_the_new_version_and_not_the_old_one :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, SOURCE)
	defer stop_index(indexed)
	old := index.retain(indexed.snapshot)
	defer index.release(old)
	before := contents(old)

	change_in_index(indexed, "game/player.odin", "package game\n\ncure :: proc() {}\n")
	testing.expect_value(t, len(index.exported(indexed.snapshot, {name = "cure"})), 1)
	testing.expect_value(t, len(index.exported(indexed.snapshot, {name = "heal"})), 0)
	testing.expect_value(t, len(index.search(indexed.snapshot, {text = "heal"})), 0)
	testing.expect_value(t, len(index.procedures_accepting(indexed.snapshot, {type = "int", name_prefix = "heal"})), 0)
	expect_lines(t, contents(old), before)
}

@(test)
created_and_deleted_files_come_and_go :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, SOURCE)
	defer stop_index(indexed)
	change_in_index(indexed, "tools/tool.odin", "package tools\n\nhammer :: 1\n")
	_, is_known := index.find_package(indexed.snapshot, at("/work/tools"))
	testing.expect(t, is_known)
	change_in_index(indexed, "tools/tool.odin", nil)
	_, is_known = index.find_package(indexed.snapshot, at("/work/tools"))
	testing.expect(t, !is_known)
	testing.expect_value(t, len(index.exported(indexed.snapshot, {name = "hammer"})), 0)

	change_in_index(indexed, "game/player.odin", nil)
	_, is_known = index.find_package(indexed.snapshot, at("/work/game"))
	testing.expect(t, is_known)
	testing.expect_value(t, len(index.packages(indexed.snapshot, "game")), 1)
	change_in_index(indexed, "game/enemy.odin", nil)
	testing.expect_value(t, len(index.packages(indexed.snapshot, "game")), 0)
}

@(test)
a_package_takes_the_name_of_its_newest_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "package old_name\n")
	defer stop_index(indexed)
	change_in_index(indexed, "main.odin", "package new_name\n")
	testing.expect_value(t, index.packages(indexed.snapshot, "")[0].name, "new_name")
}

@(test)
files_are_found_by_a_directory_above_them :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "\n=== game/player.odin\npackage game\n=== game/ai/enemy.odin\npackage ai\n=== games/other.odin\npackage games\n")
	defer stop_index(indexed)
	found := index.files_under(indexed.snapshot, {at("/work/game")})
	slice.sort(found)
	expect_lines(t, found, {"/work/game/ai/enemy.odin", "/work/game/player.odin"})
}

@(test)
many_edits_leave_the_same_index_as_a_fresh_one :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, SOURCE)
	defer stop_index(indexed)
	files := make(map[string]string)
	for file in indexed.files {
		files[file.path] = file.source.text
	}
	paths := []string{"main.odin", "game/player.odin", "game/enemy.odin", "game/boss.odin", "tools/tool.odin", "core/fmt/fmt.odin", "core/fmt/other.odin"}
	imports := []string{"../game", "game", "../tools", "core:fmt"}
	for step in 0 ..< 200 {
		path := rand.choice(paths)
		if rand.float32() < 0.2 {
			delete_key(&files, path)
			change_in_index(indexed, path, nil)
		} else {
			folder := path[:max(0, strings.last_index_byte(path, '/'))]
			name := folder[strings.last_index_byte(folder, '/') + 1:]
			code := fmt.tprintf("package %s\n\nimport \"%s\"\n\nstep_%d :: proc(amount: int) {{}}\nBody :: struct {{}}\nheal :: proc(body: Body) {{}}\n", name if name != "" else "main", rand.choice(imports), step)
			files[path] = code
			change_in_index(indexed, path, code)
		}
		testing.expectf(t, arenas.live_count(&indexed.indexes) <= 12, "%d parts are alive", arenas.live_count(&indexed.indexes))
	}
	source := strings.builder_make()
	for path, code in files {
		fmt.sbprintf(&source, "=== %s\n%s", path, code)
	}
	fresh := start_index(t, strings.to_string(source))
	defer stop_index(fresh)
	expect_lines(t, contents(indexed.snapshot), contents(fresh.snapshot))
}

@(test)
a_file_changed_again_and_again_takes_no_other_file_along :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, SOURCE)
	defer stop_index(indexed)
	for i in 0 ..< 5 {
		change_in_index(indexed, "game/player.odin", fmt.tprintf("package game\n\nedit_%d :: 1\n", i))
	}
	testing.expect_value(t, len(index.exported(indexed.snapshot, {name = "attack"})), 1)
	testing.expect_value(t, len(index.exported(indexed.snapshot, {name = "start"})), 1)
	testing.expect_value(t, len(index.exported(indexed.snapshot, {name = "edit_", is_prefix = true})), 1)
}

@(test)
a_version_that_already_hides_a_file_stays_as_it_is :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, SOURCE)
	defer stop_index(indexed)
	change_in_index(indexed, "game/player.odin", "package game\n")
	old := index.retain(indexed.snapshot)
	defer index.release(old)
	before := contents(old)
	change_in_index(indexed, "game/enemy.odin", "package game\n")
	testing.expect_value(t, len(index.exported(indexed.snapshot, {name = "attack"})), 0)
	expect_lines(t, contents(old), before)
}

@(test)
edits_of_many_files_leave_few_parts :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, SOURCE)
	defer stop_index(indexed)
	for i in 0 ..< 100 {
		change_in_index(indexed, fmt.tprintf("game/file_%d.odin", i), fmt.tprintf("package game\n\nname_%d :: 1\n", i))
	}
	testing.expect_value(t, len(index.exported(indexed.snapshot, {name = "name_", is_prefix = true})), 100)
	testing.expectf(t, arenas.live_count(&indexed.indexes) <= 10, "%d parts are alive", arenas.live_count(&indexed.indexes))
}

@(test)
names_that_left_a_file_lead_to_no_procedure :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := `
=== game/player.odin
package game

Player :: struct {}
Body :: struct {}
Path :: struct {}
heal :: proc(player: Player) {}
move :: proc(body: Body) {}
join :: proc(items: $T/[]$E) {}
greet :: proc(hero: Hero) {}
open :: proc(target: Target) {}
=== game/names.odin
package game

everyone :: proc{heal}
cure :: heal
Hero :: Player
Target :: union { Player }
Knight :: struct { using body: Body }
Row :: distinct []int
`
	indexed := start_index(t, source)
	defer stop_index(indexed)
	names_for :: proc(indexed: ^Indexed, type: string) -> string {
		names := make([dynamic]string)
		for found in index.procedures_accepting(indexed.snapshot, {type = native_text(type)}) {
			append(&names, found.name)
		}
		slice.sort(names[:])
		return strings.join(names[:], " ")
	}
	testing.expect_value(t, names_for(indexed, `"/work/game".Player`), "cure everyone greet heal open")
	testing.expect_value(t, names_for(indexed, `"/work/game".Knight`), "move")
	testing.expect_value(t, names_for(indexed, `"/work/game".Row`), "join")
	change_in_index(indexed, "game/names.odin", "package game\n\nother :: 1\n")
	testing.expect_value(t, names_for(indexed, `"/work/game".Player`), "heal")
	testing.expect_value(t, names_for(indexed, `"/work/game".Knight`), "")
	testing.expect_value(t, names_for(indexed, `"/work/game".Row`), "")
}
