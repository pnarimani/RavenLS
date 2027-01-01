package unit_tests

import "../../src/arenas"
import "../../src/files"
import "../../src/machine"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "core:fmt"
import "core:mem/virtual"
import "../../src/tasks"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
Disk :: struct {
	directory: string,
	pool:      arenas.Pool,
	store:     files.Store,
}

@(private = "file")
begin_disk :: proc(t: ^testing.T, disk: ^Disk, paths: []string) {
	temporary, error := os.make_directory_temp("", "ravenls-files-*", context.temp_allocator)
	testing.expect(t, error == nil)
	disk.directory = workspace.canonical_path(temporary, context.temp_allocator)
	for path in paths {
		write_in(t, disk, path, "package game\n")
	}
	arenas.init(&disk.pool, syntax.ARENA_LIMITS)
	files.init_store(&disk.store, &disk.pool)
}

@(private = "file")
end_disk :: proc(disk: ^Disk) {
	files.destroy_store(&disk.store)
	arenas.destroy(&disk.pool)
	os.remove_all(disk.directory)
}

@(private = "file")
in_disk :: proc(disk: ^Disk, path: string) -> string {
	joined, _ := os.join_path({disk.directory, path}, context.temp_allocator)
	return joined
}

@(private = "file")
write_in :: proc(t: ^testing.T, disk: ^Disk, path, text: string) {
	full := in_disk(disk, path)
	os.make_directory_all(os.dir(full))
	testing.expect(t, os.write_entire_file(full, text) == nil)
}

@(private = "file")
change_on :: proc(disk: ^Disk, root: ^files.Root, paths: []string) -> (next: ^files.Root, changed: []string) {
	walk: files.Walk
	files.init_walk(&walk, {disk.directory}, allocator = context.temp_allocator)
	full := make([]string, len(paths), context.temp_allocator)
	for path, i in paths {
		full[i] = in_disk(disk, path)
	}
	files.gather(&walk, root, full)
	return files.apply(root, walk.facts[:], allocator = context.temp_allocator)
}

@(test)
a_change_keeps_the_listings_it_does_not_touch :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a/one.odin", "b/two.odin"})
	defer end_disk(&disk)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)

	write_in(t, &disk, "a/one.odin", "package game\n\nx :: 1\n")
	after, changed := change_on(&disk, before, {"a/one.odin"})
	defer files.release(after)

	testing.expect(t, files.listing(after, in_disk(&disk, "b")) == files.listing(before, in_disk(&disk, "b")))
	testing.expect(t, files.listing(after, in_disk(&disk, "a")) != files.listing(before, in_disk(&disk, "a")))
	testing.expect(t, after.disk_revision > before.disk_revision)
	testing.expect(t, slice.contains(changed, in_disk(&disk, "a/one.odin")))
}

@(test)
nothing_changes_when_nothing_on_disk_did :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a/one.odin"})
	defer end_disk(&disk)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)
	after, changed := change_on(&disk, before, {"a/one.odin"})
	testing.expect(t, after == nil || len(changed) == 1)
	if after != nil {
		files.release(after)
	}
}

@(test)
a_file_rewritten_after_the_root_was_made_is_not_read_as_the_old_one :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a/one.odin"})
	defer end_disk(&disk)
	account: machine.Account
	files.charge_to(&disk.store, &account)
	machine.set_budget(&account, 1 << 30)
	root := files.scan_now(&disk.store, {disk.directory})
	defer files.release(root)

	first, result := files.read(root, in_disk(&disk, "a/one.odin"))
	testing.expect_value(t, result, files.Read_Result.Ok)
	syntax.release(first)

	write_in(t, &disk, "a/one.odin", "package game\n\nchanged :: 1\n")
	machine.set_budget(&account, 0)
	machine.reclaim(&account)
	second, changed := files.read(root, in_disk(&disk, "a/one.odin"))
	testing.expect_value(t, changed, files.Read_Result.Changed)
	testing.expect(t, second == nil)
	testing.expect_value(t, len(files.take_pending(&disk.store, context.temp_allocator)), 1)
}

@(test)
a_deleted_folder_takes_every_file_under_it_along :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a/b/c/deep.odin", "a/top.odin", "keep.odin"})
	defer end_disk(&disk)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)

	os.remove_all(in_disk(&disk, "a"))
	after, changed := change_on(&disk, before, {"a"})
	defer files.release(after)

	testing.expect(t, files.listing(after, in_disk(&disk, "a/b/c")) == nil)
	testing.expect(t, files.entry(after, in_disk(&disk, "keep.odin")) != nil)
	testing.expect(t, slice.contains(changed, in_disk(&disk, "a/b/c/deep.odin")))
	testing.expect(t, slice.contains(changed, in_disk(&disk, "a/top.odin")))
}

@(test)
an_open_document_is_read_from_the_editor :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a/one.odin"})
	defer end_disk(&disk)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)

	typed := syntax.create(&disk.pool, in_disk(&disk, "a/one.odin"), 2, "package typed\n")
	defer syntax.release(typed)
	opened := files.open_document(before, typed)
	defer files.release(opened)
	read, _ := files.read(opened, typed.path)
	testing.expect(t, read == typed)
	syntax.release(read)
	testing.expect_value(t, opened.disk_revision, before.disk_revision)

	closed := files.close_document(opened, typed.path)
	defer files.release(closed)
	saved, result := files.read(closed, typed.path)
	testing.expect_value(t, result, files.Read_Result.Ok)
	if saved != nil {
		testing.expect(t, strings.contains(saved.text, "package game"))
		syntax.release(saved)
	}
}

@(private = "file")
read_text :: proc(t: ^testing.T, disk: ^Disk, root: ^files.Root, path: string, loc := #caller_location) -> ^syntax.File {
	file, result := files.read(root, in_disk(disk, path))
	testing.expect_value(t, result, files.Read_Result.Ok, loc = loc)
	return file
}

@(test)
a_file_is_loaded_once_until_it_changes :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a.odin"})
	defer end_disk(&disk)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)
	first := read_text(t, &disk, before, "a.odin")
	second := read_text(t, &disk, before, "a.odin")
	testing.expect(t, first == second)
	missing, result := files.read(before, in_disk(&disk, "missing.odin"))
	testing.expect(t, missing == nil)
	testing.expect_value(t, result, files.Read_Result.Missing)

	write_in(t, &disk, "a.odin", "package changed\n")
	after, _ := change_on(&disk, before, {"a.odin"})
	defer files.release(after)
	third := read_text(t, &disk, after, "a.odin")
	testing.expect_value(t, third.text, "package changed\n")
	testing.expect_value(t, first.text, "package game\n")
	testing.expect(t, first.content != third.content)
	syntax.release(first)
	syntax.release(second)
	syntax.release(third)
}

@(test)
unchanged_content_stays_one_file_when_its_entry_is_made_again :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a.odin"})
	defer end_disk(&disk)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)

	walk: files.Walk
	files.init_walk(&walk, {disk.directory}, allocator = context.temp_allocator)
	files.list(&walk, disk.directory)
	for &found in walk.facts[0].files {
		found.is_racy = !found.is_racy
		found.is_unchanged = true
	}
	after, changed := files.apply(before, walk.facts[:], allocator = context.temp_allocator)
	defer files.release(after)
	testing.expect_value(t, len(changed), 0)

	old := read_text(t, &disk, before, "a.odin")
	defer syntax.release(old)
	new := read_text(t, &disk, after, "a.odin")
	defer syntax.release(new)
	testing.expect_value(t, new.content, old.content)
	testing.expect(t, new == old, "the same text was loaded as a second file")
}

@(test)
a_file_rewritten_with_the_same_stamp_right_after_is_read_again :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a.odin"})
	defer end_disk(&disk)
	path := in_disk(&disk, "a.odin")
	now := time.now()
	testing.expect_value(t, os.change_times(path, now, now), nil)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)
	first := read_text(t, &disk, before, "a.odin")
	defer syntax.release(first)

	write_in(t, &disk, "a.odin", "package swap\n")
	testing.expect_value(t, os.change_times(path, now, now), nil)
	after, changed := change_on(&disk, before, {"a.odin"})
	defer files.release(after)
	testing.expect(t, slice.contains(changed, path))
	second := read_text(t, &disk, after, "a.odin")
	defer syntax.release(second)
	testing.expect_value(t, second.text, "package swap\n")
}

@(test)
an_empty_file_is_read_like_any_other :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {})
	defer end_disk(&disk)
	write_in(t, &disk, "a.odin", "")
	root := files.scan_now(&disk.store, {disk.directory})
	defer files.release(root)
	file := read_text(t, &disk, root, "a.odin")
	defer syntax.release(file)
	testing.expect_value(t, file.text, "")
	testing.expect(t, files.listing(root, "") == nil)
}

@(test)
rarely_used_files_make_room_for_new_ones :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a.odin", "b.odin", "c.odin"})
	defer end_disk(&disk)
	root := files.scan_now(&disk.store, {disk.directory})
	defer files.release(root)
	visit :: proc(t: ^testing.T, disk: ^Disk, root: ^files.Root, path: string) {
		file := read_text(t, disk, root, path)
		_ = syntax.tree(file)
		syntax.release(file)
		files.measure(root, in_disk(disk, path))
	}
	visit(t, &disk, root, "a.odin")
	one_tree := files.loaded_memory(&disk.store)
	testing.expect(t, one_tree > 10 * len("package game\n"), "the budget does not count the tree")
	files.limit(&disk.store, 2 * one_tree)
	for name in ([]string{"b.odin", "a.odin", "c.odin"}) {
		visit(t, &disk, root, name)
	}
	testing.expect_value(t, arenas.live_count(&disk.pool), 2)
	testing.expect(t, files.entry(root, in_disk(&disk, "a.odin")).content.loaded != nil)
	testing.expect(t, files.entry(root, in_disk(&disk, "b.odin")).content.loaded == nil)
	testing.expect(t, files.entry(root, in_disk(&disk, "c.odin")).content.loaded != nil)
}

@(test)
a_file_in_use_is_not_forgotten :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"used.odin", "other.odin"})
	defer end_disk(&disk)
	account: machine.Account
	files.charge_to(&disk.store, &account)
	machine.set_budget(&account, 1)
	root := files.scan_now(&disk.store, {disk.directory})
	defer files.release(root)
	used := read_text(t, &disk, root, "used.odin")
	other := read_text(t, &disk, root, "other.odin")
	machine.reclaim(&account)
	again := read_text(t, &disk, root, "used.odin")
	testing.expect(t, used == again, "forgetting a file in use only creates a second copy")
	syntax.release(again)
	syntax.release(other)
	syntax.release(used)
	machine.reclaim(&account)
	testing.expect_value(t, files.loaded_memory(&disk.store), 0)
}

@(test)
a_file_created_later_joins_its_package_once_reported :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"game/a.odin"})
	defer end_disk(&disk)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)
	game := in_disk(&disk, "game")
	target := workspace.host_target()
	write_in(t, &disk, "game/b.odin", "package game\n")
	testing.expect_value(t, len(files.package_files(before, game, target, context.temp_allocator)), 1)
	after, _ := change_on(&disk, before, {"game/b.odin"})
	defer files.release(after)
	testing.expect_value(t, len(files.package_files(after, game, target, context.temp_allocator)), 2)
}

@(test)
an_unsaved_file_belongs_to_its_package :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"game/a.odin"})
	defer end_disk(&disk)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)
	unsaved := syntax.create(&disk.pool, in_disk(&disk, "game/unsaved.odin"), 1, "package game\n")
	defer syntax.release(unsaved)
	opened := files.open_document(before, unsaved)
	defer files.release(opened)
	found := files.package_files(opened, in_disk(&disk, "game"), workspace.host_target(), context.temp_allocator)
	testing.expect_value(t, len(found), 2)
	testing.expect(t, slice.contains(found, unsaved.path))
}

@(test)
a_directory_outside_the_scan_is_listed_on_first_use :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"project/main.odin", "elsewhere/kit.odin"})
	defer end_disk(&disk)
	root := files.scan_now(&disk.store, {in_disk(&disk, "project")})
	defer files.release(root)
	elsewhere := in_disk(&disk, "elsewhere")
	testing.expect(t, files.listing(root, elsewhere) == nil)
	found := files.package_files(root, elsewhere, workspace.host_target(), context.temp_allocator)
	testing.expect_value(t, len(found), 1)
	testing.expect(t, files.has_pending(&disk.store), "nothing asked for the directory to be followed")
}

@(test)
a_change_in_an_excluded_folder_that_was_imported_is_noticed :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"main.odin", "vendor/kit/kit.odin"})
	defer end_disk(&disk)
	before := files.scan_now(&disk.store, {disk.directory}, {"vendor"})
	defer files.release(before)
	files.package_files(before, in_disk(&disk, "vendor/kit"), workspace.host_target(), context.temp_allocator)
	old := read_text(t, &disk, before, "vendor/kit/kit.odin")
	defer syntax.release(old)

	write_in(t, &disk, "vendor/kit/kit.odin", "package renamed\n")
	walk: files.Walk
	files.init_walk(&walk, {disk.directory}, {"vendor"}, allocator = context.temp_allocator)
	files.gather(&walk, before, {in_disk(&disk, "vendor/kit/kit.odin")})
	after, changed := files.apply(before, walk.facts[:], allocator = context.temp_allocator)

	testing.expect(t, after != nil && slice.contains(changed, in_disk(&disk, "vendor/kit/kit.odin")), "the change was skipped")
	if after != nil {
		defer files.release(after)
		new := read_text(t, &disk, after, "vendor/kit/kit.odin")
		defer syntax.release(new)
		testing.expect_value(t, new.text, "package renamed\n")
	}
}

@(test)
removing_a_link_keeps_the_folder_it_pointed_to :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a/one.odin", "b/two.odin"})
	defer end_disk(&disk)
	testing.expect(t, testkit.create_link(in_disk(&disk, "b"), in_disk(&disk, "a/link")) == nil)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)

	testing.expect_value(t, os.remove(in_disk(&disk, "a/link")), nil)
	after, changed := change_on(&disk, before, {"a/link"})

	if after != nil {
		defer files.release(after)
		kept := files.listing(after, in_disk(&disk, "b"))
		testing.expect(t, kept != nil && kept.is_listed, "the folder that still exists was dropped")
	}
	testing.expect(t, !slice.contains(changed, in_disk(&disk, "b/two.odin")))
}

@(test)
a_file_that_vanished_unnoticed_counts_as_changed :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a.odin"})
	defer end_disk(&disk)
	root := files.scan_now(&disk.store, {disk.directory})
	defer files.release(root)

	testing.expect_value(t, os.remove(in_disk(&disk, "a.odin")), nil)
	file, result := files.read(root, in_disk(&disk, "a.odin"))

	testing.expect(t, file == nil)
	testing.expect_value(t, result, files.Read_Result.Changed)
}

@(test)
verifying_notices_an_imported_folder_that_appears_later :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"project/main.odin"})
	defer end_disk(&disk)
	project := in_disk(&disk, "project")
	before := files.scan_now(&disk.store, {project})
	defer files.release(before)
	shared := in_disk(&disk, "shared")
	testing.expect_value(t, len(files.package_files(before, shared, workspace.host_target(), context.temp_allocator)), 0)

	write_in(t, &disk, "shared/shared.odin", "package shared\n")
	walk: files.Walk
	files.init_walk(&walk, {project}, allocator = context.temp_allocator)
	files.verify(&walk, before)
	after, _ := files.apply(before, walk.facts[:], allocator = context.temp_allocator)

	testing.expect(t, after != nil, "the folder was never looked at again")
	if after != nil {
		defer files.release(after)
		testing.expect_value(t, len(files.package_files(after, shared, workspace.host_target(), context.temp_allocator)), 1)
	}
}

@(test)
verifying_across_workers_finds_every_change :: proc(t: ^testing.T) {
	disk: Disk
	paths := make([]string, 100, context.temp_allocator)
	for &path, i in paths {
		path = fmt.tprintf("folder_%d/file.odin", i)
	}
	begin_disk(t, &disk, paths)
	defer end_disk(&disk)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)
	for i in 0 ..< 100 {
		switch i % 4 {
		case 1:
			write_in(t, &disk, fmt.tprintf("folder_%d/added.odin", i), "package game\n")
		case 2:
			testing.expect_value(t, os.remove_all(in_disk(&disk, fmt.tprintf("folder_%d", i))), nil)
		case 3:
			write_in(t, &disk, fmt.tprintf("folder_%d/inner/new.odin", i), "package inner\n")
		}
	}
	pool: tasks.Pool
	tasks.start(&pool, 4)
	defer tasks.stop(&pool)

	alone: files.Walk
	files.init_walk(&alone, {disk.directory}, allocator = context.temp_allocator)
	files.verify(&alone, before)
	single, expected := files.apply(before, alone.facts[:], allocator = context.temp_allocator)
	defer files.release(single)

	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	shared: files.Walk
	files.init_walk(&shared, {disk.directory}, allocator = virtual.arena_allocator(&arena))
	files.verify(&shared, before, helpers = &pool)
	after, changed := files.apply(before, shared.facts[:], allocator = context.temp_allocator)
	defer files.release(after)

	slice.sort(expected)
	slice.sort(changed)
	testing.expect_value(t, len(changed), 75)
	testing.expect(t, slice.equal(changed, expected), "the workers found other changes than one thread did")
}

@(test)
verifying_across_workers_compares_folders_their_parent_did_not_list :: proc(t: ^testing.T) {
	disk: Disk
	paths := make([]string, 100, context.temp_allocator)
	for &path, i in paths {
		path = fmt.tprintf("folder_%d/file.odin", i)
	}
	begin_disk(t, &disk, paths)
	defer end_disk(&disk)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)
	for i in 0 ..< 100 {
		write_in(t, &disk, fmt.tprintf("folder_%d/inner/new.odin", i), "package inner\n")
		inner := in_disk(&disk, fmt.tprintf("folder_%d/inner", i))
		files.package_files(before, inner, workspace.host_target(), context.temp_allocator)
	}
	pool: tasks.Pool
	tasks.start(&pool, 4)
	defer tasks.stop(&pool)

	alone: files.Walk
	files.init_walk(&alone, {disk.directory}, allocator = context.temp_allocator)
	files.verify(&alone, before)
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	shared: files.Walk
	files.init_walk(&shared, {disk.directory}, allocator = virtual.arena_allocator(&arena))
	files.verify(&shared, before, helpers = &pool)

	expected := count_unchanged(alone.facts[:])
	testing.expect(t, expected > 0, "nothing was recent enough to compare")
	testing.expect_value(t, count_unchanged(shared.facts[:]), expected)
}

@(private = "file")
count_unchanged :: proc(facts: []files.Fact) -> (count: int) {
	for fact in facts {
		for file in fact.files {
			count += int(file.is_unchanged)
		}
	}
	return
}

@(test)
a_folder_that_cannot_be_read_keeps_what_was_known :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		disk: Disk
		begin_disk(t, &disk, {"a/one.odin"})
		defer end_disk(&disk)
		before := files.scan_now(&disk.store, {disk.directory})
		defer files.release(before)
		folder := in_disk(&disk, "a")

		testing.expect_value(t, os.change_mode(folder, {}), nil)
		after, changed := change_on(&disk, before, {"a"})
		testing.expect_value(t, os.change_mode(folder, {.Read_User, .Write_User, .Execute_User}), nil)

		testing.expect_value(t, len(changed), 0)
		current := after if after != nil else before
		testing.expect_value(t, len(files.listing(current, folder).entries), 1)
		if after != nil {
			files.release(after)
		}
	}
}

@(test)
a_new_file_read_about_before_the_scan_landed_is_not_told_as_changed :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a.odin"})
	defer end_disk(&disk)
	unscanned := files.scan_now(&disk.store, {})
	defer files.release(unscanned)
	walk: files.Walk
	files.init_walk(&walk, {disk.directory}, allocator = context.temp_allocator)
	files.gather(&walk, unscanned, {in_disk(&disk, "a.odin")})
	scanned := files.scan_now(&disk.store, {disk.directory})
	defer files.release(scanned)

	after, changed := files.apply(scanned, walk.facts[:], allocator = context.temp_allocator)

	testing.expectf(t, len(changed) == 0, "told about %v", changed)
	if after != nil {
		files.release(after)
	}
}

@(test)
a_folder_listed_before_the_first_scan_is_left_to_the_scan :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a/one.odin"})
	defer end_disk(&disk)
	unscanned := files.create_root(&disk.store)
	defer files.release(unscanned)

	listed := files.package_files(unscanned, in_disk(&disk, "a"), workspace.host_target(), context.temp_allocator)

	testing.expect_value(t, len(listed), 1)
	testing.expect(t, !files.has_pending(&disk.store), "the folder was reported although the scan will find it")
}

@(test)
a_folder_listed_for_a_request_is_told_as_changed_only_once :: proc(t: ^testing.T) {
	disk: Disk
	begin_disk(t, &disk, {"a/one.odin", "b/two.odin"})
	defer end_disk(&disk)
	scanned := files.scan_now(&disk.store, {in_disk(&disk, "a")})
	defer files.release(scanned)
	listed := files.package_files(scanned, in_disk(&disk, "b"), workspace.host_target(), context.temp_allocator)
	testing.expect_value(t, len(listed), 1)
	walk: files.Walk
	files.init_walk(&walk, {disk.directory}, allocator = context.temp_allocator)
	files.gather(&walk, scanned, {in_disk(&disk, "b")})

	adopted, first := files.apply(scanned, walk.facts[:], allocator = context.temp_allocator)
	testing.expect_value(t, len(first), 1)
	if !testing.expect(t, adopted != nil) {
		return
	}
	defer files.release(adopted)
	again, second := files.apply(adopted, walk.facts[:], allocator = context.temp_allocator)

	testing.expectf(t, len(second) == 0, "told again about %v", second)
	if again != nil {
		files.release(again)
	}
}

@(private = "file")
expect_changes_below_the_root :: proc(t: ^testing.T, was_lost: bool, expected: []string, loc := #caller_location) {
	disk: Disk
	begin_disk(t, &disk, {"a/one.odin", "a/inner/two.odin", "b/three.odin", "c/four.odin"})
	defer end_disk(&disk)
	before := files.scan_now(&disk.store, {disk.directory})
	defer files.release(before)

	write_in(t, &disk, "a/inner/two.odin", "package changed\n\nx :: 12345\n")
	write_in(t, &disk, "fresh/deep/new.odin", "package fresh\n")
	write_in(t, &disk, "a/inner/late/new.odin", "package late\n")
	testing.expect_value(t, os.remove(in_disk(&disk, "b/three.odin")), nil)
	testing.expect_value(t, os.remove_all(in_disk(&disk, "c")), nil)

	walk: files.Walk
	files.init_walk(&walk, {disk.directory}, allocator = context.temp_allocator)
	files.gather(&walk, before, {disk.directory}, lost = {was_lost})
	after, changed := files.apply(before, walk.facts[:], allocator = context.temp_allocator)
	if after != nil {
		files.release(after)
	}
	found := make([dynamic]string, context.temp_allocator)
	for path in changed {
		if strings.has_suffix(path, ".odin") {
			append(&found, testkit.slashed(strings.trim_prefix(path, disk.directory)))
		}
	}
	slice.sort(found[:])
	expect_lines(t, found[:], expected, loc)
}

@(test)
lost_events_are_looked_for_in_every_folder_below :: proc(t: ^testing.T) {
	expect_changes_below_the_root(t, true, {"/a/inner/late/new.odin", "/a/inner/two.odin", "/b/three.odin", "/c/four.odin", "/fresh/deep/new.odin"})
}

@(test)
a_report_of_the_root_finds_the_folders_that_are_new_in_it :: proc(t: ^testing.T) {
	expect_changes_below_the_root(t, false, {"/c/four.odin", "/fresh/deep/new.odin"})
}
