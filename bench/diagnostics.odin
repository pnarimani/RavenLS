package bench

import "../src/compiler"
import "../src/server"
import "../src/services/checking"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"

EDIT_TO_SYNTAX_ERRORS :: Benchmark{"edit to published syntax errors", Latency{5 * time.Millisecond, 2_000, edit_to_syntax_errors}}
EDIT_TO_CHECK :: Benchmark{"edit to the call that starts the check", Latency{checking.PLUGGED_IN_PAUSE + 5 * time.Millisecond, 120, edit_to_check}}
EDIT_TO_COMPILER_ERRORS :: Benchmark{"edit to compiler errors, small package", Latency{200 * time.Millisecond, 120, edit_to_compiler_errors}}

DIAGNOSTICS_MEMORY :: Benchmark{"memory for 5,000 edits with errors", Memory{150 << 20, edit_with_errors}}

@(private = "file")
SLOW_WARMUP_COUNT :: 5
@(private = "file")
STARTED_FILE :: "started"
PRETENDED_COMPILER :: "odin.exe" when ODIN_OS == .Windows else "odin"

edit_to_syntax_errors :: proc(recorder: ^Recorder) {
	project: Project
	line := open_real_code(&project)
	defer close_project(&project)
	recorder.is_failed = !wait_for_diagnostics(&project, true)
	for next_sample(recorder) {
		edit := encode_syntax_edit(&project, line)
		begin(recorder)
		server.post(project.running, edit)
		recorder.is_failed ||= !wait_for_diagnostics(&project, true)
		end(recorder)
		free_all(context.temp_allocator)
	}
}

edit_with_errors :: proc() {
	EDITS :: 5_000
	CHECK_INTERVAL :: 250
	project: Project
	line := open_real_code(&project)
	defer close_project(&project)
	for i in 0 ..< EDITS {
		if i % CHECK_INTERVAL == 0 {
			time.sleep(3 * checking.TYPING_PAUSE)
		}
		server.post(project.running, encode_syntax_edit(&project, line))
		if !wait_for_diagnostics(&project, true) {
			fmt.println("no diagnostics after an edit")
			os.exit(1)
		}
		free_all(context.temp_allocator)
	}
}

@(private = "file")
open_real_code :: proc(project: ^Project) -> (line: u32) {
	code := real_code()
	defer delete(code)
	open_project(project, code, ODIN_ROOT)
	return u32(strings.count(code[:strings.index(code, TYPED_AFTER) + len(TYPED_AFTER)], "\n"))
}

@(private = "file")
encode_syntax_edit :: proc(project: ^Project, line: u32) -> string {
	is_insertion := project.version % 2 == 0
	return encode_edit(project, {{line, 0}, {line, 0 if is_insertion else 1}}, ")" if is_insertion else "")
}

edit_to_check :: proc(recorder: ^Recorder) {
	recorder.skipped = WARMUP_COUNT - SLOW_WARMUP_COUNT
	root, _ := os.make_directory_temp("", "ravenls-bench-root-*", context.allocator)
	defer delete(root)
	defer os.remove_all(root)
	for directory in ([]string{"base", "core"}) {
		path, _ := os.join_path({root, directory}, context.temp_allocator)
		_ = os.make_directory(path)
	}
	started_file, _ := os.join_path({root, STARTED_FILE}, context.allocator)
	defer delete(started_file)
	own_path, _ := os.get_absolute_path(os.args[0], context.temp_allocator)
	pretended, _ := os.join_path({root, PRETENDED_COMPILER}, context.temp_allocator)
	_ = os.symlink(own_path, pretended)

	project: Project
	open_project(&project, SMALL_PROGRAM, root)
	defer close_project(&project)
	recorder.is_failed = !wait_for_diagnostics(&project, false)
	until_running := make([dynamic]time.Duration)
	defer delete(until_running)
	for next_sample(recorder) {
		_ = os.remove(started_file)
		edit := encode_edit(&project, {{5, 14}, {5, 15}}, "2" if project.version % 2 == 0 else "1")
		begin(recorder)
		edited := recorder.started
		server.post(project.running, edit)
		running, has_failed := wait_for_start(started_file)
		append(&until_running, time.tick_diff(edited, running))
		recorder.started = time.tick_add(time.tick_now(), -time.tick_diff(edited, compiler.last_start_time()))
		end(recorder)
		recorder.is_failed ||= has_failed || time.tick_diff(edited, compiler.last_start_time()) <= 0 || !wait_for_diagnostics(&project, false)
		free_all(context.temp_allocator)
	}
	print_unlimited("  until the compiler process runs", until_running[:])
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
	print_unlimited("  the compiler alone, without the pause", alone[:])
}

@(private = "file")
print_unlimited :: proc(name: string, durations: []time.Duration) {
	slice.sort(durations)
	if len(durations) > 0 {
		fmt.printfln("%-44s %10s %10s %10s", name, milliseconds(percentile(durations, 50)), milliseconds(percentile(durations, 99)), milliseconds(durations[len(durations) - 1]))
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
