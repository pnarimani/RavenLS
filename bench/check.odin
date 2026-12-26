package bench

import "../src/check"
import "../src/workspace"
import "../tests/testkit"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

CHECK_PROJECT :: Benchmark{"ravenls check, 100 packages with 24,000 lines", Latency{time.Second, 20, check_whole_project}}
CHECK_FILE :: Benchmark{"ravenls check of one file among 100 packages", Latency{500 * time.Millisecond, 20, check_one_file}}

CHECK_SHARED_FILE :: Benchmark{"ravenls check of one file that 100 packages import", Latency{time.Second, 20, check_shared_file}}

CHECK_LARGE_PACKAGE :: Benchmark{"ravenls check, one package with 20,000 lines", Latency{time.Second, 10, check_large_package}}

@(private = "file")
PACKAGE_COUNT :: 100
@(private = "file")
PROCEDURES_IN_A_PACKAGE :: 20

@(private = "file")
create_project :: proc() -> (directory: string) {
	library, _ := testkit.parse_project(testkit.COROUTINE_LIBRARY)
	files := slice.to_dynamic(library)
	for i in 0 ..< PACKAGE_COUNT {
		code := strings.builder_make()
		fmt.sbprintf(&code, "package game_%d\n\nimport \"../co\"\n", i)
		if i % 10 != 0 {
			fmt.sbprintf(&code, "import previous \"../game_%d\"\n", i - 1)
		}
		for k in 0 ..< PROCEDURES_IN_A_PACKAGE {
			fmt.sbprintf(&code, "\nwalk_%d :: proc(names: []string) {{\n\tpath := make([]int, 10)\n", k)
			if k == 0 {
				strings.write_string(&code, "\tdefer delete(path)\n")
			}
			fmt.sbprintf(&code, "\tfor name, i in names {{\n\t\tpath[i %% len(path)] = len(name)\n\t\tif i > 3 {{\n\t\t\t%swalk_%d(names[i:])\n\t\t}}\n\t}}\n", "previous." if i % 10 != 0 else "", (k + 1) % PROCEDURES_IN_A_PACKAGE if i % 10 != 0 else k)
			strings.write_string(&code, "\tco.wait(1)\n")
			if k > 0 {
				strings.write_string(&code, "\tdelete(path)\n")
			}
			strings.write_string(&code, "}\n")
		}
		append(&files, testkit.Project_File{path = fmt.aprintf("game_%d/game.odin", i), source = {text = strings.to_string(code)}})
	}
	directory = testkit.create_directory(files[:])
	testkit.configure_odin_root(directory, ODIN_ROOT)
	return workspace.canonical_path(directory)
}

@(private = "file")
project_directory: string

@(private = "file")
PROJECT := Setup {
	build = proc() {
		project_directory = create_project()
	},
	tear_down = proc() {
		os.remove_all(project_directory)
	},
}

@(private = "file")
shared_project :: proc() -> string {
	use_setup(&PROJECT)
	return project_directory
}

@(private = "file")
create_large_package :: proc() -> (directory: string) {
	FILES :: 40
	PROCEDURES :: 45
	library, _ := testkit.parse_project(testkit.COROUTINE_LIBRARY)
	files := slice.to_dynamic(library)
	for i in 0 ..< FILES {
		code := strings.builder_make()
		fmt.sbprintf(&code, "package game\n\nimport \"../co\"\n\nopen_%d :: proc() {{\n\tpath := make([]int, 10)\n\tdefer delete(path)\n\tco.wait(1)\n}}\n", i)
		for k in 0 ..< PROCEDURES {
			fmt.sbprintf(&code, "\nstep_%d_%d :: proc(names: []string) -> int {{\n\ttotal := 0\n\tfor name, i in names {{\n\t\ttotal += len(name) * i\n\t\tif total > 100 {{\n\t\t\ttotal -= i\n\t\t}}\n\t}}\n", i, k)
			if i + 1 < FILES {
				fmt.sbprintf(&code, "\treturn total + step_%d_%d(names)\n}}\n", i + 1, k)
			} else {
				strings.write_string(&code, "\treturn total\n}\n")
			}
		}
		append(&files, testkit.Project_File{path = fmt.aprintf("game/file_%d.odin", i), source = {text = strings.to_string(code)}})
	}
	directory = testkit.create_directory(files[:])
	testkit.configure_odin_root(directory, ODIN_ROOT)
	return workspace.canonical_path(directory)
}

@(private = "file")
check_paths :: proc(recorder: ^Recorder, directory: string, paths: []string, expected: int, told := "") {
	for next_sample(recorder) {
		begin(recorder)
		answer := check.run(paths, directory, allocator = context.temp_allocator)
		end(recorder)
		warnings := strings.count(answer.output, "warning: ")
		if answer.exit_code != (1 if expected > 0 else 0) || warnings != expected || answer.messages != told {
			fmt.eprintfln("exit %d, %d warnings, messages: %s", answer.exit_code, warnings, answer.messages)
			recorder.is_failed = true
		}
		free_all(context.temp_allocator)
	}
}

check_whole_project :: proc(recorder: ^Recorder) {
	check_paths(recorder, shared_project(), nil, PACKAGE_COUNT)
}

check_one_file :: proc(recorder: ^Recorder) {
	check_paths(recorder, shared_project(), {"game_55/game.odin"}, 5)
}

check_shared_file :: proc(recorder: ^Recorder) {
	check_paths(recorder, shared_project(), {"co/co.odin"}, 0, "note: 100 problems in other files are not shown.\n")
}

check_large_package :: proc(recorder: ^Recorder) {
	directory := create_large_package()
	defer os.remove_all(directory)
	check_paths(recorder, directory, nil, 40)
}
