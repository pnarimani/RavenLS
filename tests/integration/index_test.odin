package integration_tests

import "../../src/arenas"
import "../../src/index"
import "../../src/syntax"
import "../../src/tasks"
import "../../src/workspace"
import "core:mem/virtual"
import "core:reflect"
import "core:strings"
import "core:testing"

@(private = "file")
LARGE_FILE :: 100_000

@(private = "file")
Comparison :: struct {
	pool:         ^arenas.Pool,
	settings:     ^workspace.Settings,
	place:        index.Place,
	path:         string,
	declarations: int,
	memory:       int,
	size:         int,
	same:         bool,
}

@(private = "file")
compare_outline_with_tree :: proc(data: rawptr) {
	comparison := (^Comparison)(data)
	outlined := workspace.read_from_disk(comparison.pool, comparison.path, "")
	defer syntax.release(outlined)
	whole := workspace.read_from_disk(comparison.pool, comparison.path, "")
	defer syntax.release(whole)
	_ = syntax.outline(outlined)
	comparison.memory = syntax.memory_of(outlined)
	comparison.size = len(outlined.text)
	ours := index.draft_file(outlined, comparison.place, comparison.settings, context.temp_allocator)
	expected := index.draft_file(whole, comparison.place, comparison.settings, context.temp_allocator)
	comparison.declarations = len(ours.declarations)
	comparison.same = reflect.equal(ours, expected, true)
}

@(test)
outlines_index_every_library_file_like_whole_trees :: proc(t: ^testing.T) {
	listing: virtual.Arena
	defer virtual.arena_destroy(&listing)
	context.allocator = virtual.arena_allocator(&listing)
	pool, settings_pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	arenas.init(&settings_pool, workspace.SETTINGS_ARENA_LIMITS)
	defer arenas.destroy(&settings_pool)
	settings := workspace.load_settings(&settings_pool, nil)
	defer workspace.release_settings(settings)

	comparisons := make([dynamic]Comparison)
	for collection in ([]string{"base", "core", "vendor"}) {
		for pkg in workspace.survey_packages(strings.concatenate({ODIN_ROOT, "/", collection})) {
			for file in pkg.files {
				append(&comparisons, Comparison{pool = &pool, settings = settings, place = {directory = pkg.directory}, path = file.path})
			}
		}
	}
	workers: tasks.Pool
	tasks.start(&workers, 8)
	for &comparison in comparisons {
		tasks.submit(&workers, .Interactive, compare_outline_with_tree, &comparison)
	}
	tasks.stop(&workers)

	declarations := 0
	for comparison in comparisons {
		testing.expectf(t, comparison.same, "%s is indexed differently", comparison.path)
		if comparison.size > LARGE_FILE {
			testing.expectf(t, comparison.memory <= comparison.size * workspace.OUTLINE_BYTES_PER_CODE_BYTE, "%s needs %d bytes", comparison.path, comparison.memory)
		}
		declarations += comparison.declarations
	}
	testing.expectf(t, declarations > 100_000, "only %d declarations were compared", declarations)
}
