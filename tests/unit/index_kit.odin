package unit_tests

import "../../src/arenas"
import "../../src/index"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "base:runtime"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:testing"

WORKSPACE :: "/work"

Indexed :: struct {
	t:         ^testing.T,
	sources:   arenas.Pool,
	indexes:   arenas.Pool,
	settings:  workspace.Settings,
	files:     []testkit.Project_File,
	snapshot:  ^index.Snapshot,
	allocator: runtime.Allocator,
}

index_settings :: proc(target := "linux_amd64", defines: []workspace.Define = nil) -> (settings: workspace.Settings) {
	settings.roots = slice.clone([]string{WORKSPACE}, context.temp_allocator)
	settings.collections = slice.clone([]workspace.Collection{{"base", "/odin/base"}, {"core", "/odin/core"}, {"vendor", "/odin/vendor"}}, context.temp_allocator)
	settings.target, _ = workspace.parse_target(target)
	settings.defines = defines
	return
}

place_in_index :: proc(path: string) -> (full_path: string, place: index.Place) {
	folder := path[:max(0, strings.last_index_byte(path, '/'))]
	for collection in ([]string{"base", "core", "vendor"}) {
		if strings.has_prefix(folder, collection) && strings.has_prefix(folder[len(collection):], "/") {
			return fmt.tprintf("/odin/%s", path), {fmt.tprintf("/odin/%s", folder), fmt.tprintf("%s:%s", collection, folder[len(collection) + 1:]), false, false, ""}
		}
	}
	directory := WORKSPACE if folder == "" else fmt.tprintf("%s/%s", WORKSPACE, folder)
	return fmt.tprintf("%s/%s", WORKSPACE, path), {directory, "", true, false, ""}
}

start_index :: proc(t: ^testing.T, source: string, settings := workspace.Settings{}, loc := #caller_location) -> ^Indexed {
	indexed := new(Indexed, context.temp_allocator)
	indexed.t = t
	indexed.settings = settings if settings.roots != nil else index_settings()
	arenas.init(&indexed.sources, syntax.ARENA_LIMITS, context.temp_allocator)
	arenas.init(&indexed.indexes, index.ARENA_LIMITS, context.temp_allocator)
	problem: string
	indexed.files, problem = testkit.parse_project(source)
	testing.expect_value(t, problem, "", loc = loc)

	segments := make([dynamic]^index.Segment, context.temp_allocator)
	for is_in_workspace in ([]bool{true, false}) {
		drafts := make([dynamic]index.Draft, context.temp_allocator)
		for file in indexed.files {
			if _, place := place_in_index(file.path); place.is_in_workspace == is_in_workspace {
				append(&drafts, draft_for_index(indexed, file.path, file.source.text))
			}
		}
		if len(drafts) > 0 {
			append(&segments, index.create_segment(&indexed.indexes, drafts[:]))
		}
	}
	indexed.snapshot = index.create(&indexed.indexes, segments[:])
	for segment in segments {
		index.release_segment(segment)
	}
	return indexed
}

segment_of :: proc(indexed: ^Indexed, path, code: string) -> ^index.Segment {
	return index.create_segment(&indexed.indexes, {draft_for_index(indexed, path, code)})
}

draft_for_index :: proc(indexed: ^Indexed, path, code: string) -> index.Draft {
	full_path, place := place_in_index(path)
	file := syntax.create(&indexed.sources, full_path, 1, code)
	defer syntax.release(file)
	return index.draft_file(file, place, &indexed.settings, context.temp_allocator)
}

change_in_index :: proc(indexed: ^Indexed, path: string, code: Maybe(string)) {
	full_path, _ := place_in_index(path)
	update: index.Update
	if new_code, exists := code.?; exists {
		update = index.plan_update(&indexed.indexes, indexed.snapshot, {full_path}, {draft_for_index(indexed, path, new_code)}, context.temp_allocator)
	} else {
		update = index.plan_update(&indexed.indexes, indexed.snapshot, {full_path}, nil, context.temp_allocator)
	}
	defer index.release_update(update)
	next := index.apply_update(&indexed.indexes, indexed.snapshot, update)
	index.release(indexed.snapshot)
	indexed.snapshot = next
}

stop_index :: proc(indexed: ^Indexed) {
	index.release(indexed.snapshot)
	testing.expect_value(indexed.t, arenas.live_count(&indexed.indexes), 0)
	testing.expect_value(indexed.t, arenas.live_count(&indexed.sources), 0)
	arenas.destroy(&indexed.indexes)
	arenas.destroy(&indexed.sources)
}

expect_lines :: proc(t: ^testing.T, actual, expected: []string, loc := #caller_location) {
	testing.expectf(
		t,
		slice.equal(actual, expected),
		"expected:\n%s\nbut got:\n%s",
		strings.join(expected, "\n", context.temp_allocator),
		strings.join(actual, "\n", context.temp_allocator),
		loc = loc,
	)
}
