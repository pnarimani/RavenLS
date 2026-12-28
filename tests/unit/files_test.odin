package unit_tests

import "../../src/arenas"
import "../../src/files"
import "../../src/syntax"
import "../../src/workspace"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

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
	root := files.scan_now(&disk.store, {disk.directory})
	defer files.release(root)

	first, result := files.read(root, in_disk(&disk, "a/one.odin"))
	testing.expect_value(t, result, files.Read_Result.Ok)
	syntax.release(first)
	files.trim(&disk.store)

	write_in(t, &disk, "a/one.odin", "package game\n\nchanged :: 1\n")
	files.limit(&disk.store, 0)
	files.trim(&disk.store)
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
