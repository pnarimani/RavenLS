package bench

import "../src/syntax"
import "../src/tasks"
import "../src/workspace"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:sync"

READ_EVERYTHING :: "--read-everything"
MEMORY_BENCHMARK :: "memory to parse every collection"
MEMORY_LIMIT :: 300 << 20
MIN_PARSED_FILES :: 1_000

Reading :: struct {
	reader: workspace.Bulk_Reader,
	files:  int,
}

File_To_Read :: struct {
	reading: ^Reading,
	path:    string,
}

run_memory_benchmark :: proc() -> (passed: bool) {
	rounds: [ROUND_COUNT]int
	fmt.printfln("%-44s %10s %10s", "benchmark", "peak", "limit")
	for &peak in rounds {
		state, output, _, error := os.process_exec({command = {os.args[0], READ_EVERYTHING}}, context.allocator)
		read: bool
		peak, read = strconv.parse_int(strings.trim_space(string(output)))
		if error != nil || state.exit_code != 0 || !read {
			fmt.printfln("%-44s DID NOT FINISH", MEMORY_BENCHMARK)
			return false
		}
		fmt.printfln("%-44s %10s %10s", MEMORY_BENCHMARK, megabytes(peak), megabytes(MEMORY_LIMIT))
	}
	slice.sort(rounds[:])
	typical := rounds[ROUND_COUNT / 2]
	passed = typical <= MEMORY_LIMIT
	fmt.printfln("%-44s %s: the median peak is %s", MEMORY_BENCHMARK, "PASSED" if passed else "TOO MUCH", megabytes(typical))
	return
}

read_everything :: proc() {
	reading: Reading
	workspace.init_bulk_reader(&reading.reader)
	workers: tasks.Pool
	tasks.start(&workers, clamp(os.get_processor_core_count(), 2, 16))
	for collection in ([]string{"base", "core", "vendor"}) {
		root := strings.concatenate({ODIN_ROOT, "/", collection})
		for found in workspace.list_packages(root) {
			for path in workspace.list_package_files(found.directory, workspace.host_target()) {
				file := new(File_To_Read)
				file^ = {&reading, path}
				tasks.submit(&workers, .Interactive, parse_one, file)
			}
			free_all(context.temp_allocator)
		}
	}
	tasks.stop(&workers)
	fmt.assertf(reading.files > MIN_PARSED_FILES, "only %d files were parsed", reading.files)
	fmt.println(peak_memory())
}

@(private = "file")
parse_one :: proc(data: rawptr) {
	file := (^File_To_Read)(data)
	workspace.visit_in_bulk(&file.reading.reader, file.path, file.reading, proc(file: ^syntax.File, reading: ^Reading) {
		_ = syntax.tree(file)
		sync.atomic_add(&reading.files, 1)
	})
	free_all(context.temp_allocator)
}

@(private = "file")
megabytes :: proc(bytes: int) -> string {
	return fmt.tprintf("%.1f MB", f64(bytes) / (1 << 20))
}
