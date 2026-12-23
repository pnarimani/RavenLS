package integration_tests

import "../../src/workspace"
import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
the_installed_compiler_tells_where_odin_lives :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	root, problem := workspace.find_odin_root("", "")
	testing.expect_value(t, problem, "")
	expected, _ := os.clean_path(ODIN_ROOT, context.allocator)
	testing.expect_value(t, root, expected)
}

@(test)
the_host_target_is_one_that_the_compiler_accepts :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	target := workspace.host_target()
	testing.expect(t, target.name != "")
	files, _ := testkit.parse_project("package main\n\nmain :: proc() {}\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	state, _, errors, error := os.process_exec({command = {"odin", "check", directory, strings.concatenate({"-target:", target.name})}}, context.allocator)
	testing.expectf(t, error == nil && state.success, "%q is refused: %s", target.name, errors)

	parsed, is_known := workspace.parse_target(target.name)
	testing.expect(t, is_known)
	testing.expect_value(t, parsed, target)
}
