package integration_tests

import "../../src/workspace"
import "core:os"
import "core:testing"

@(test)
the_installed_compiler_tells_where_odin_lives :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	root, problem := workspace.find_odin_root("", "")
	testing.expect_value(t, problem, "")
	expected, _ := os.clean_path(ODIN_ROOT, context.allocator)
	testing.expect_value(t, root, expected)
}
