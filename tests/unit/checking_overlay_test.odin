package unit_tests

import "../../src/arenas"
import "../../src/services/checking"
import "../../src/syntax"
import "../testkit"
import "core:encoding/json"
import "core:fmt"
import format "core:odin/tool-format"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
Overlay_Trial :: struct {
	t:       ^testing.T,
	pool:    arenas.Pool,
	overlay: checking.Overlay,
	parent:  string,
}

@(private = "file")
begin_overlay :: proc(trial: ^Overlay_Trial, t: ^testing.T) {
	trial.t = t

	{
		context.allocator = context.temp_allocator
		trial.parent = testkit.create_directory(nil)
	}
	arenas.init(&trial.pool, syntax.ARENA_LIMITS)
	checking.init_overlay(&trial.overlay, trial.parent)
}

@(private = "file")
end_overlay :: proc(trial: ^Overlay_Trial) {
	checking.destroy_overlay(&trial.overlay)
	left, _ := os.read_all_directory_by_path(trial.parent, context.temp_allocator)
	testing.expect_value(trial.t, len(left), 0)
	arenas.destroy(&trial.pool)
	testkit.remove_directory(trial.parent)
}

@(private = "file")
replaced_code :: proc(trial: ^Overlay_Trial, path, name: string) -> (code: string, ok: bool) {
	content, error := os.read_entire_file(path, context.temp_allocator)
	overlay: format.Overlay
	testing.expect_value(trial.t, error, nil)
	testing.expect_value(trial.t, json.unmarshal(content, &overlay, allocator = context.temp_allocator), nil)
	replacement := overlay.replace[name] or_return
	replaced, read_error := os.read_entire_file(replacement, context.temp_allocator)
	return string(replaced), read_error == nil
}

@(private = "file")
expect_replaced :: proc(trial: ^Overlay_Trial, path, name, expected: string, loc := #caller_location) {
	code, ok := replaced_code(trial, path, name)
	testing.expect(trial.t, ok, "the file is not replaced", loc = loc)
	testing.expect_value(trial.t, code, expected, loc = loc)
}

@(test)
unsaved_files_are_handed_over_with_their_newest_text :: proc(t: ^testing.T) {
	trial: Overlay_Trial
	begin_overlay(&trial, t)
	defer end_overlay(&trial)
	main := syntax.create(&trial.pool, "/my \"game\"/größe.odin", 1, "package game\n")
	defer syntax.release(main)
	player := syntax.create(&trial.pool, "/game/player.odin", 1, "package player\n")
	defer syntax.release(player)
	path, ok := checking.write_overlay(&trial.overlay, {main, player})
	testing.expect(t, ok)
	expect_replaced(&trial, path, main.path, "package game\n")
	expect_replaced(&trial, path, player.path, "package player\n")

	edited := syntax.create(&trial.pool, main.path, 2, "package\n")
	defer syntax.release(edited)
	path, ok = checking.write_overlay(&trial.overlay, {edited})
	testing.expect(t, ok)
	expect_replaced(&trial, path, main.path, "package\n")
	_, is_still_replaced := replaced_code(&trial, path, player.path)
	testing.expect(t, !is_still_replaced)
	left, _ := os.read_all_directory_by_path(os.dir(path), context.temp_allocator)
	testing.expect_value(t, len(left), 2)
}

@(test)
nothing_is_written_when_every_file_is_saved :: proc(t: ^testing.T) {
	trial: Overlay_Trial
	begin_overlay(&trial, t)
	defer end_overlay(&trial)
	path, ok := checking.write_overlay(&trial.overlay, nil)
	testing.expect(t, ok)
	testing.expect_value(t, path, "")
	created, _ := os.read_all_directory_by_path(trial.parent, context.temp_allocator)
	testing.expect_value(t, len(created), 0)
}

@(test)
an_unchanged_file_is_not_written_again :: proc(t: ^testing.T) {
	trial: Overlay_Trial
	begin_overlay(&trial, t)
	defer end_overlay(&trial)
	main := syntax.create(&trial.pool, "/game/main.odin", 1, "package game\n")
	defer syntax.release(main)
	path, _ := checking.write_overlay(&trial.overlay, {main})
	written := trial.overlay.files_written
	_, _ = checking.write_overlay(&trial.overlay, {main})
	testing.expect_value(t, trial.overlay.files_written, written)
	expect_replaced(&trial, path, main.path, "package game\n")
}

@(test)
an_overlay_recovers_when_its_directory_is_cleaned_up :: proc(t: ^testing.T) {
	trial: Overlay_Trial
	begin_overlay(&trial, t)
	defer end_overlay(&trial)
	main := syntax.create(&trial.pool, "/game/main.odin", 1, "package game\n")
	defer syntax.release(main)
	path, _ := checking.write_overlay(&trial.overlay, {main})
	_ = os.remove_all(os.dir(path))
	path, _ = checking.write_overlay(&trial.overlay, {main})
	expect_replaced(&trial, path, main.path, "package game\n")
}

@(test)
an_overlay_without_a_temporary_directory_fails :: proc(t: ^testing.T) {
	overlay: checking.Overlay
	checking.init_overlay(&overlay, "/no/such/directory")
	defer checking.destroy_overlay(&overlay)
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	main := syntax.create(&pool, "/game/main.odin", 1, "package game\n")
	defer syntax.release(main)
	_, ok := checking.write_overlay(&overlay, {main})
	testing.expect(t, !ok)
}

@(test)
only_the_user_may_read_unsaved_text :: proc(t: ^testing.T) {
	if testkit.posix_permissions_unavailable() {
		return
	}
	trial: Overlay_Trial
	begin_overlay(&trial, t)
	defer end_overlay(&trial)
	main := syntax.create(&trial.pool, "/game/main.odin", 1, "package game\n")
	defer syntax.release(main)
	path, _ := checking.write_overlay(&trial.overlay, {main})
	info, _ := os.stat(os.dir(path), context.temp_allocator)
	testing.expect_value(t, info.mode & os.Permissions_All, os.Permissions{.Read_User, .Write_User, .Execute_User})
}

@(test)
text_left_behind_by_servers_that_are_gone_is_removed :: proc(t: ^testing.T) {
	if testkit.symbolic_links_unavailable() {
		return
	}
	context.allocator = context.temp_allocator
	parent := testkit.create_directory(nil)
	defer testkit.remove_directory(parent)
	elsewhere := testkit.create_directory(nil)
	defer testkit.remove_directory(elsewhere)
	testkit.write_file(elsewhere, "kept.odin", "package kept\n")
	running := fmt.tprintf("ravenls-%d-3", os.get_pid())
	testkit.write_file(parent, "ravenls-2147483600-1/1.odin", "package game\n")
	testkit.write_file(parent, fmt.tprintf("%s/1.odin", running), "package game\n")
	testkit.write_file(parent, "ravenls-bench-4/1.odin", "package game\n")
	testkit.write_file(parent, "ravenls-2147483600-file", "")
	testkit.write_file(parent, "other-2147483600-1/1.odin", "package game\n")
	link, _ := os.join_path({parent, "ravenls-2147483600-link"}, context.allocator)
	inner_link, _ := os.join_path({parent, "ravenls-2147483600-1", "link"}, context.allocator)
	testing.expect(t, os.symlink(elsewhere, link) == nil)
	testing.expect(t, os.symlink(elsewhere, inner_link) == nil)

	checking.remove_leftovers(parent)

	left, _ := os.read_all_directory_by_path(parent, context.allocator)
	names := make([dynamic]string)
	for entry in left {
		append(&names, entry.name)
	}
	slice.sort(names[:])
	expected := []string{"ravenls-2147483600-file", "ravenls-2147483600-link", running, "ravenls-bench-4", "other-2147483600-1"}
	slice.sort(expected)
	testing.expectf(t, slice.equal(names[:], expected), "left are %q", names[:])
	testing.expect(t, os.exists(strings.concatenate({elsewhere, "/kept.odin"})))
}
