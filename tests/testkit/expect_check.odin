package testkit

import "../../src/check"
import "../../src/sema"
import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "core:testing"

Check_Run :: struct {
	arguments: []string,
	folder:    string,
	output:    string,
	messages:  string,
	exit_code: int,
}

Checked_Project :: struct {
	t:          ^testing.T,
	directory:  string,
	binary:     string,
	step_limit: int,
}

open_checked_project :: proc(t: ^testing.T, source: string, uses_binary := false, loc := #caller_location) -> (project: Checked_Project) {
	context.allocator = context.temp_allocator
	project.t = t
	project.directory = create_directory(parse_or_report(t, source, loc))
	if uses_binary {
		binary := os.get_env(RAVENLS.variable, context.allocator)
		project.binary, _ = os.get_absolute_path(binary if binary != "" else RAVENLS.default_path, context.allocator)
	}
	return
}

close_checked_project :: proc(project: Checked_Project) {
	remove_directory(project.directory)
}

expect_check :: proc(project: Checked_Project, expected: Check_Run, loc := #caller_location) {
	context.allocator = context.temp_allocator
	answer := run_check(project, expected.arguments, expected.folder)
	output := strings.trim_prefix(expected.output, "\n")
	messages := strings.trim_prefix(expected.messages, "\n")
	testing.expectf(project.t, answer.output == output, "the output is\n%s\nnot\n%s", answer.output, output, loc = loc)
	testing.expectf(project.t, answer.messages == messages, "the messages are\n%s\nnot\n%s", answer.messages, messages, loc = loc)
	testing.expectf(project.t, answer.exit_code == expected.exit_code, "the exit code is %d, not %d", answer.exit_code, expected.exit_code, loc = loc)
}

run_check :: proc(project: Checked_Project, arguments: []string, folder := "", environment: []string = nil, allocator := context.temp_allocator) -> check.Answer {
	directory := path_in(project.directory, folder, context.temp_allocator)
	if project.binary == "" {
		return run_check_in_process(project, arguments, directory, allocator)
	}
	command := make([dynamic]string, context.temp_allocator)
	append(&command, project.binary, "check")
	append(&command, ..arguments)
	state, output, messages, error := os.process_exec({command = command[:], working_dir = directory, env = environment}, allocator)
	fmt.assertf(error == nil, "could not run %s: %v", project.binary, error)
	return {string(output), string(messages), state.exit_code}
}

@(private = "file")
run_check_in_process :: proc(project: Checked_Project, arguments: []string, directory: string, allocator: runtime.Allocator) -> check.Answer {
	tracking: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracking, runtime.heap_allocator(), runtime.heap_allocator())
	defer mem.tracking_allocator_destroy(&tracking)
	context.allocator = mem.tracking_allocator(&tracking)
	answer := check.run(arguments, directory, step_limit = project.step_limit if project.step_limit > 0 else sema.MAX_STEPS, allocator = allocator)
	for _, leak in tracking.allocation_map {
		testing.expectf(project.t, false, "%v leaked %d bytes", leak.location, leak.size)
	}
	return answer
}

expect_one_check :: proc(t: ^testing.T, source: string, expected: Check_Run, loc: runtime.Source_Code_Location = #caller_location) {
	project := open_checked_project(t, source, loc = loc)
	defer close_checked_project(project)
	expect_check(project, expected, loc)
}

create_compiler :: proc(directory, script: string) {
	write_file(directory, "compiler/odin", fmt.tprintf("#!/bin/sh\nexport ODIN_ROOT='%s'\nodin='%s/odin'\n%s", ODIN_ROOT, ODIN_ROOT, script))
	for folder in ([]string{"base", "core", "vendor"}) {
		error := create_link(path_in(ODIN_ROOT, folder, context.temp_allocator), path_in(directory, join_source("compiler/", folder), context.temp_allocator))
		fmt.assertf(error == nil, "could not link the %s folder of the compiler: %v", folder, error)
	}
	error := os.chmod(path_in(directory, "compiler/odin", context.temp_allocator), os.perm(0o755))
	fmt.assertf(error == nil, "could not make the compiler executable: %v", error)
}
