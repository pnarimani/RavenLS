package integration_tests

import "../../src/workspace"
import "../testkit"
import "core:os"
import "core:testing"

@(private)
REAL_PACKAGES :: []string {
	"base/runtime",
	"core/fmt",
	"core/net",
	"core/strings",
	"core/encoding/json",
	"core/math/linalg",
	"core/sys/posix",
	"core/odin/parser",
	"vendor/raylib",
	"vendor/libc-shim",
}

@(private)
Real_File :: struct {
	path:  string,
	uri:   string,
	code:  string,
}

@(private)
start_for_real_code :: proc(t: ^testing.T) -> (client: ^testkit.Client, files: []Real_File) {
	found := make([dynamic]Real_File)
	for name in REAL_PACKAGES {
		directory, _ := os.join_path({ODIN_ROOT, name}, context.allocator)
		for path in workspace.list_package_files(directory, workspace.host_target()) {
			code, _ := os.read_entire_file(path, context.allocator)
			append(&found, Real_File{path, workspace.uri_from_path(path), string(code)})
		}
	}
	testing.expectf(t, len(found) > 100, "only %d files were found", len(found))
	project, _ := testkit.parse_project("package game\n")
	return testkit.start_in_process_server(t, project, testkit.default_options()), found[:]
}
