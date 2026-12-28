#+build !windows
package unit_tests

import "../../src/workspace"
import "../testkit"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:testing"
import "core:time"

@(test)
the_server_goes_on_while_settings_are_slow_to_read :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := connect(t, "\n=== main.odin\npackage game\n=== extra/e.odin\npackage extra\n", testkit.default_options())
	defer testkit.disconnect(client)
	config := testkit.path_in(client.directory, workspace.CONFIG_NAME, context.temp_allocator)
	testing.expect(t, posix.mkfifo(strings.clone_to_cstring(config), {.IRUSR, .IWUSR}) == .OK)

	testkit.change_folders(client, {"extra"})
	request := testkit.send_request(client, "test/noSuchMethod", struct {}{})
	_, answered := testkit.wait_for_answer(client, request, 5 * time.Second)

	testing.expect(t, os.write_entire_file(config, "{}") == nil)
	testing.expect(t, answered, "the owner waited for the settings")
	if !answered {
		_, _ = testkit.wait_for_answer(client, request)
	}
	_ = os.remove(config)
}
