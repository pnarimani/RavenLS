package bench

import "../src/server"
import "../src/services/checking"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"

EDIT_TO_SYNTAX_ERRORS :: Benchmark{"edit to published syntax errors", Latency{5 * time.Millisecond, 2_000, edit_to_syntax_errors}}
EDIT_TO_CHECK :: Benchmark{"edit to the start of the check", Latency{checking.TYPING_PAUSE + 5 * time.Millisecond, 120, edit_to_check}}
EDIT_TO_COMPILER_ERRORS :: Benchmark{"edit to compiler errors, small package", Latency{checking.TYPING_PAUSE + 100 * time.Millisecond, 120, edit_to_compiler_errors}}

@(private = "file")
SLOW_WARMUP_COUNT :: 5
@(private = "file")
STARTED_FILE :: "started"
PRETENDED_COMPILER :: "odin.exe" when ODIN_OS == .Windows else "odin"

edit_to_syntax_errors :: proc(recorder: ^Recorder) {
	code := real_code()
	defer delete(code)
	line := u32(strings.count(code[:strings.index(code, TYPED_AFTER) + len(TYPED_AFTER)], "\n"))
	project: Project
	open_project(&project, code, ODIN_ROOT)
	defer close_project(&project)
	recorder.is_failed = !wait_for_diagnostics(&project, true)
	for next_sample(recorder) {
		is_insertion := project.version % 2 == 0
		edit := encode_edit(&project, {{line, 0}, {line, 0 if is_insertion else 1}}, ")" if is_insertion else "")
		begin(recorder)
		server.post(project.running, edit)
		recorder.is_failed ||= !wait_for_diagnostics(&project, true)
		end(recorder)
		free_all(context.temp_allocator)
	}
}

edit_to_check :: proc(recorder: ^Recorder) {
	recorder.skipped = WARMUP_COUNT - SLOW_WARMUP_COUNT
	root, _ := os.make_directory_temp("", "odinls-bench-root-*", context.allocator)
	defer delete(root)
	defer os.remove_all(root)
	for directory in ([]string{"base", "core"}) {
		path, _ := os.join_path({root, directory}, context.temp_allocator)
		_ = os.make_directory(path)
	}
	started_file, _ := os.join_path({root, STARTED_FILE}, context.allocator)
	defer delete(started_file)
	own_path, _ := os.get_absolute_path(os.args[0], context.temp_allocator)
	compiler, _ := os.join_path({root, PRETENDED_COMPILER}, context.temp_allocator)
	_ = os.symlink(own_path, compiler)

	project: Project
	open_project(&project, SMALL_PROGRAM, root)
	defer close_project(&project)
	recorder.is_failed = !wait_for_diagnostics(&project, false)
	for next_sample(recorder) {
		_ = os.remove(started_file)
		edit := encode_edit(&project, {{5, 14}, {5, 15}}, "2" if project.version % 2 == 0 else "1")
		begin(recorder)
		edited := recorder.started
		server.post(project.running, edit)
		started: time.Tick
		started, recorder.is_failed = wait_for_start(started_file)
		recorder.started = time.tick_add(time.tick_now(), -time.tick_diff(edited, started))
		end(recorder)
		recorder.is_failed ||= !wait_for_diagnostics(&project, false)
		free_all(context.temp_allocator)
	}
}

edit_to_compiler_errors :: proc(recorder: ^Recorder) {
	recorder.skipped = WARMUP_COUNT - SLOW_WARMUP_COUNT
	project: Project
	open_project(&project, SMALL_PROGRAM, ODIN_ROOT)
	defer close_project(&project)
	recorder.is_failed = !wait_for_diagnostics(&project, false)
	alone := make([dynamic]time.Duration)
	defer delete(alone)
	for next_sample(recorder) {
		has_error := project.version % 2 == 0
		edit := encode_edit(&project, {{5, 14}, {5, 15}}, "x" if has_error else "1")
		begin(recorder)
		server.post(project.running, edit)
		recorder.is_failed ||= !wait_for_diagnostics(&project, has_error)
		end(recorder)
		append(&alone, time_of_compiler(project.directory))
		free_all(context.temp_allocator)
	}
	slice.sort(alone[:])
	if len(alone) > 0 {
		fmt.printfln("%-44s %10s %10s %10s", "  the compiler alone, without the pause", milliseconds(percentile(alone[:], 50)), milliseconds(percentile(alone[:], 99)), milliseconds(alone[len(alone) - 1]))
	}
}

pretend_to_be_compiler :: proc() {
	if os.args[1] == "help" {
		fmt.println("\t-json-errors\n\t-overlay:<filename>\n\t-workspace")
		return
	}
	now := time.tick_now()
	root := os.get_env("ODIN_ROOT", context.allocator)
	fresh, _ := os.join_path({root, "fresh"}, context.allocator)
	started_file, _ := os.join_path({root, STARTED_FILE}, context.allocator)
	_ = os.write_entire_file(fresh, fmt.tprint(now._nsec))
	_ = os.rename(fresh, started_file)
}

@(private = "file")
wait_for_start :: proc(path: string) -> (started: time.Tick, is_failed: bool) {
	began := time.tick_now()
	for time.tick_since(began) < 10 * time.Second {
		if content, error := os.read_entire_file(path, context.temp_allocator); error == nil {
			nanoseconds, ok := strconv.parse_i64(string(content))
			return {nanoseconds}, !ok
		}
		time.sleep(time.Millisecond)
	}
	return {}, true
}

@(private = "file")
time_of_compiler :: proc(directory: string) -> time.Duration {
	compiler, _ := os.join_path({ODIN_ROOT, PRETENDED_COMPILER}, context.temp_allocator)
	started := time.tick_now()
	_, _, _, error := os.process_exec({command = {compiler, "check", directory, "-json-errors", "-no-entry-point"}}, context.temp_allocator)
	fmt.assertf(error == nil, "could not run the compiler: %v", error)
	return time.tick_since(started)
}
