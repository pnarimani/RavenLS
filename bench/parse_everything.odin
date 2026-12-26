package bench

import "../src/machine"
import "../src/syntax"
import "../src/tasks"
import "../src/workspace"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"

PARSE_EVERYTHING :: Benchmark{"memory to parse every collection", Memory{LOW_MEMORY, read_everything}}

MIN_PARSED_FILES :: 1_000

Reading :: struct {
	reader: workspace.Bulk_Reader,
	files:  int,
}

File_To_Read :: struct {
	reading: ^Reading,
	path:    string,
}

read_everything :: proc() {
	reading: Reading
	workspace.init_bulk_reader(&reading.reader, machine.limits_for(0, simulated.pressure).reading)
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
