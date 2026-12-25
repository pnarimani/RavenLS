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

at :: proc(path: string) -> string {
	return workspace.canonical_path(path, context.temp_allocator)
}

index_settings :: proc(target := "linux_amd64", defines: []workspace.Define = nil) -> (settings: workspace.Settings) {
	settings.roots = slice.clone([]string{at(WORKSPACE)}, context.temp_allocator)
	settings.collections = slice.clone([]workspace.Collection{{"base", at("/odin/base")}, {"core", at("/odin/core")}, {"vendor", at("/odin/vendor")}}, context.temp_allocator)
	settings.target, _ = workspace.parse_target(target)
	settings.defines = defines
	return
}

place_in_index :: proc(path: string) -> (full_path: string, place: index.Place) {
	folder := path[:max(0, strings.last_index_byte(path, '/'))]
	for collection in ([]string{"base", "core", "vendor"}) {
		if strings.has_prefix(folder, collection) && strings.has_prefix(folder[len(collection):], "/") {
			return at(fmt.tprintf("/odin/%s", path)), {at(fmt.tprintf("/odin/%s", folder)), fmt.tprintf("%s:%s", collection, folder[len(collection) + 1:]), false, false, ""}
		}
	}
	directory := at(WORKSPACE) if folder == "" else at(fmt.tprintf("%s/%s", WORKSPACE, folder))
	return at(fmt.tprintf("%s/%s", WORKSPACE, path)), {directory, "", true, false, ""}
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
		slice.equal(actual, native_texts(expected)),
		"expected:\n%s\nbut got:\n%s",
		strings.join(expected, "\n", context.temp_allocator),
		strings.join(actual, "\n", context.temp_allocator),
		loc = loc,
	)
}

native_texts :: proc(texts: []string) -> []string {
	result := make([]string, len(texts), context.temp_allocator)
	for text, i in texts {
		result[i] = native_text(text)
	}
	return result
}

native_text :: proc(text: string) -> string {
	builder := strings.builder_make(context.temp_allocator)
	start := 0
	for i in 0 ..= len(text) {
		if i == len(text) || strings.contains_rune(" \"`\t\n(),[]{}|", rune(text[i])) {
			strings.write_string(&builder, native_token(text[start:i]))
			if i < len(text) {
				strings.write_byte(&builder, text[i])
			}
			start = i + 1
		}
	}
	return strings.to_string(builder)
}

@(private = "file")
native_token :: proc(token: string) -> string {
	for root in ([]string{WORKSPACE, "/odin"}) {
		if strings.has_prefix(token, root) && (len(token) == len(root) || token[len(root)] == '/') {
			return workspace.canonical_path(token, context.temp_allocator)
		}
	}
	return token
}
