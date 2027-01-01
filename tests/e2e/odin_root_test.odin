#+build !windows
package e2e_tests

import "../testkit"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
odin_is_asked_for_its_root_once_however_often_settings_are_read :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	tools := testkit.create_directory(nil)
	defer testkit.remove_directory(tools)
	calls := testkit.path_in(tools, "calls")
	script := fmt.tprintf("#!/bin/sh\necho \"$1\" >> '%s'\necho '%s'\n", calls, ODIN_ROOT)
	testkit.write_file(tools, "odin", script)
	testing.expect(t, os.change_mode(testkit.path_in(tools, "odin"), os.Permissions_All) == nil)

	environment := make([dynamic]string)
	inherited, _ := os.environ(context.temp_allocator)
	for variable in inherited {
		if !strings.has_prefix(variable, "PATH=") && !strings.has_prefix(variable, "ODIN_ROOT=") {
			append(&environment, variable)
		}
	}
	append(&environment, fmt.tprintf("PATH=%s:/usr/bin:/bin", tools))
	client := testkit.start_server_with_environment(t, "\n=== main.odin\npackage game\n=== extra/e.odin\npackage extra\n", environment[:])
	defer testkit.stop_server(client)

	testkit.change_folders(client, {"extra"})
	testkit.change_folders(client, removed = {"extra"})
	request := testkit.send_request(client, "textDocument/hover", struct {}{})
	_, answered := testkit.wait_for_answer(client, request)
	testing.expect(t, answered)

	logged, error := os.read_entire_file(calls, context.temp_allocator)
	testing.expect(t, error == nil)
	testing.expect_value(t, strings.count(string(logged), "root\n"), 1)
}
