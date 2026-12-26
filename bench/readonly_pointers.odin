package bench

import "../src/arenas"
import "../src/index"
import "../src/lsp"
import "../src/pointer_parameters"
import "../src/request"
import "../src/snapshot"
import "../src/usages"
import "../tests/testkit"
import "core:fmt"
import "core:mem/virtual"
import "core:strings"
import "core:time"

READONLY_POINTERS :: Benchmark{"find read-only pointers in 6,000 lines", Latency{40 * time.Millisecond, 100, find_readonly_pointers}}
POINTER_FIXES :: Benchmark{"edit to the fix of a read-only pointer", Latency{10 * time.Millisecond, 500, offer_pointer_fix}}
APPLIED_POINTER_FIX :: Benchmark{"apply the fix of a read-only pointer", Latency{30 * time.Millisecond, 200, apply_pointer_fix}}

@(private = "file")
PROCEDURE_COUNT :: 100

@(private = "file")
TITLE :: "Pass 'walker' by value"

@(private = "file")
code_with_pointers :: proc() -> string {
	code := strings.builder_make()
	strings.write_string(&code, real_code())
	strings.write_string(&code, "\nWalker :: struct {\n\tsteps: [8]int,\n}\n")
	strings.write_string(&code, `
weight_of :: proc(level: int) -> (sum: int) {
	weights: [8]int
	for &weight, i in weights {
		weight = i + level
	}
	for weight in weights {
		sum += weight
	}
	return
}
`)
	for i in 0 ..< PROCEDURE_COUNT {
		fmt.sbprintf(&code, `
steps_of_%d :: proc(walker: ^Walker) -> (total: int) {{
	total = weight_of(1)
	for step in walker.steps {{
		total += step
	}}
	return
}}
`, i)
	}
	return strings.to_string(code)
}

@(private = "file")
code_that_walks :: proc(package_line: string) -> string {
	code := strings.builder_make()
	strings.write_string(&code, package_line)
	strings.write_string(&code, "\n\nwalk :: proc() {\n\twalker: Walker\n")
	for i in 0 ..< PROCEDURE_COUNT {
		fmt.sbprintf(&code, "\t_ = steps_of_%d(&walker)\n", i)
	}
	strings.write_string(&code, "}\n")
	return strings.to_string(code)
}

@(private = "file")
package_line_of :: proc(code: string) -> string {
	start := strings.index(code, "\npackage ") + 1
	return code[start:start + strings.index_byte(code[start:], '\n')]
}

find_readonly_pointers :: proc(recorder: ^Recorder) {
	code := code_with_pointers()
	files := []testkit.Project_File{
		{path = "main.odin", source = {text = code}},
		{path = "walk.odin", source = {text = code_that_walks(package_line_of(code))}},
	}
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	indexes: arenas.Pool
	arenas.init(&indexes, index.ARENA_LIMITS)
	defer arenas.destroy(&indexes)
	resolver := open_limited_resolver(directory)
	defer testkit.close_resolver(resolver)
	testkit.index_project(resolver, files, &indexes)
	client: lsp.Client
	providers: request.Providers
	for next_sample(recorder) {
		context.allocator = context.temp_allocator
		arena: virtual.Arena
		begin(recorder)
		testkit.end_resolving(resolver)
		testkit.begin_resolving(resolver)
		found: int
		{
			context.allocator = virtual.arena_allocator(&arena)
			shared: request.Shared
			ctx: request.Context
			request.begin(&ctx, &shared, &client, snapshot.retain(resolver.view), &resolver.cache, &providers)
			search: usages.Search
			usages.begin(&search, &ctx)
			file := usages.file_at(&search, testkit.path_in(resolver.directory, "main.odin"))
			for finding in pointer_parameters.find(&search, file) {
				found += 1 if finding.name == "walker" else 0
			}
			usages.end(&search)
			request.end(&ctx)
		}
		end(recorder)
		recorder.is_failed ||= found != PROCEDURE_COUNT
		virtual.arena_destroy(&arena)
		free_all(context.temp_allocator)
	}
}

offer_pointer_fix :: proc(recorder: ^Recorder) {
	fix_a_pointer(recorder, false)
}

apply_pointer_fix :: proc(recorder: ^Recorder) {
	fix_a_pointer(recorder, true)
}

@(private = "file")
fix_a_pointer :: proc(recorder: ^Recorder, is_applied: bool) {
	write_project :: proc(directory: string) {
		code := code_with_pointers()
		testkit.write_file(directory, "bench.odin", code)
		testkit.write_file(directory, "walk.odin", code_that_walks(package_line_of(code)))
	}
	code := code_with_pointers()
	declared := u32(strings.count(code[:strings.last_index(code, "(walker: ^Walker)")], "\n"))
	cursor := lsp.Position{declared, u32(len("steps_of_99 :: proc(wal"))}
	measure_a_fix(recorder, is_applied, {write_project, code, cursor, TITLE, `"changes"`})
}
