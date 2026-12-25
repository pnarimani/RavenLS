package bench

import "../src/arenas"
import "../src/services/checking"
import "../src/snapshot"
import "../src/syntax"
import "../src/workspace"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

PREPARE_CHECK :: Benchmark{"prepare a check among 500 packages", Latency{3 * time.Millisecond, 1_000, prepare_check}}

@(private = "file")
PACKAGE_COUNT :: 500
@(private = "file")
FILES_PER_PACKAGE :: 3

prepare_check :: proc(recorder: ^Recorder) {
	created, _ := os.make_directory_temp("", "ravenls-bench-*", context.allocator)
	defer delete(created)
	defer os.remove_all(created)
	root := workspace.canonical_path(created, context.allocator)
	defer delete(root)
	for i in 0 ..< PACKAGE_COUNT {
		write_package(root, i)
	}
	free_all(context.temp_allocator)

	files, settings_pool, listings_pool: arenas.Pool
	arenas.init(&files, syntax.ARENA_LIMITS)
	defer arenas.destroy(&files)
	arenas.init(&settings_pool, workspace.SETTINGS_ARENA_LIMITS)
	defer arenas.destroy(&settings_pool)
	arenas.init(&listings_pool, workspace.LISTINGS_ARENA_LIMITS)
	defer arenas.destroy(&listings_pool)
	sources: workspace.Sources
	workspace.init_sources(&sources, &files)
	defer workspace.destroy_sources(&sources)
	settings := workspace.load_settings(&settings_pool, {root})
	defer workspace.release_settings(settings)
	listings := workspace.create_listings(&listings_pool, settings.target, nil)
	defer workspace.release_listings(listings)

	graph: checking.Graph
	checking.init_graph(&graph)
	defer checking.destroy_graph(&graph)
	path, _ := os.join_path({root, "package0", "file0.odin"}, context.allocator)
	defer delete(path)
	for version := 0; next_sample(recorder); version += 1 {
		file := syntax.create(&files, path, version, fmt.tprintf("package package0\n\nvalue0 := %d\n", version))
		defer syntax.release(file)
		view := snapshot.create({settings = settings, open_files = {file}, listings = listings, sources = &sources}, context.temp_allocator)
		defer snapshot.release(view)
		if version == 0 {
			_ = checking.complete_graph(&graph, view)
		}
		begin(recorder)
		checking.update_file(&graph, view, path, true)
		interesting := checking.forget_uninteresting(&graph, view, context.temp_allocator)
		check, has_work := checking.next_check(&graph, view, {.Several_Packages})
		end(recorder)
		recorder.is_failed ||= !has_work || len(interesting) != PACKAGE_COUNT || len(check.packages) == 0
		free_all(context.temp_allocator)
	}
}

@(private = "file")
write_package :: proc(root: string, number: int) {
	directory, _ := os.join_path({root, fmt.tprintf("package%d", number)}, context.temp_allocator)
	_ = os.make_directory(directory)
	for i in 0 ..< FILES_PER_PACKAGE {
		code := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&code, "package package%d\n\n", number)
		if number > 0 {
			fmt.sbprintf(&code, "import \"../package%d\"\nimport \"../package%d\"\n", number - 1, number / 2)
		}
		fmt.sbprintf(&code, "\nvalue%d := %d\n", i, i)
		path, _ := os.join_path({directory, fmt.tprintf("file%d.odin", i)}, context.temp_allocator)
		_ = os.write_entire_file(path, strings.to_string(code))
	}
}
