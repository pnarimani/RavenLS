package bench

import "../src/arenas"
import "../src/coroutines"
import "../src/index"
import "../src/snapshot"
import "../tests/testkit"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:time"

COROUTINE_PROBLEMS :: Benchmark{"find mistakes with coroutines in 6,000 lines", Latency{40 * time.Millisecond, 100, find_coroutine_problems}}

@(private = "file")
COROUTINE_COUNT :: 100

@(private = "file")
COROUTINES_IN_A_CIRCLE :: 10

code_with_coroutines :: proc() -> string {
	code := real_code()
	first_import := strings.index(code, "\nimport ")
	project := strings.builder_make()
	strings.write_string(&project, code[:first_import])
	strings.write_string(&project, "\nimport co \"co\"")
	strings.write_string(&project, code[first_import:])
	for i in 0 ..< COROUTINE_COUNT {
		fmt.sbprintf(&project, `
walk_%d :: proc(names: []string) {{
	path := make([]int, 10)
	defer delete(path)
	for name, i in names {{
		co.wait(1)
		path[i %% len(path)] = len(name)
		if i > 3 {{
			walk_%d(names[i:])
		}}
	}}
}}
`, i, i - i % COROUTINES_IN_A_CIRCLE + (i + 1) % COROUTINES_IN_A_CIRCLE)
	}
	return strings.to_string(project)
}

find_coroutine_problems :: proc(recorder: ^Recorder) {
	main := []testkit.Project_File{{path = "main.odin", source = {text = code_with_coroutines()}}}
	library, _ := testkit.parse_project(testkit.COROUTINE_LIBRARY)
	files := slice.concatenate([][]testkit.Project_File{main, library})
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	indexes: arenas.Pool
	arenas.init(&indexes, index.ARENA_LIMITS)
	defer arenas.destroy(&indexes)
	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)
	testkit.index_project(resolver, files, &indexes)
	for next_sample(recorder) {
		context.allocator = context.temp_allocator
		begin(recorder)
		testkit.end_resolving(resolver)
		testkit.begin_resolving(resolver)
		file := snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, "main.odin"))
		found := coroutines.find(&resolver.session, file, coroutines.reach_of(resolver.view.index))
		end(recorder)
		recorder.is_failed ||= len(found) != COROUTINE_COUNT
		free_all(context.temp_allocator)
	}
}
