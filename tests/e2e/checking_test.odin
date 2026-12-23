#+build darwin, linux
package e2e_tests

import "../testkit"
import "core:strconv"
import "core:strings"
import "core:sys/posix"
import "core:testing"
import "core:time"

@(private = "file")
start_with_hanging_compiler :: proc(t: ^testing.T) -> (client: ^testkit.Client, compiler: posix.pid_t) {
	client = start_server(t, "package game\n")
	testkit.install_fake_compiler(client, "sleep 1000 &\nwait")
	testkit.change_on_disk(client, "odinls.json", `{"odin_root": "odin"}`)
	testkit.wait_for_compiler_runs(client, 1)
	runs := testkit.compiler_runs(client)
	number, _, _ := strings.partition(runs[len(runs) - 1], " ")
	pid, _ := strconv.parse_int(number)
	testing.expect(t, posix.killpg(posix.pid_t(pid), .NONE) == .OK)
	return client, posix.pid_t(pid)
}

@(private = "file")
expect_group_gone :: proc(t: ^testing.T, group: posix.pid_t, loc := #caller_location) {
	started := time.tick_now()
	for posix.killpg(group, .NONE) == .OK {
		if time.tick_since(started) > 5 * time.Second {
			testing.expect(t, false, "the compiler is still running", loc = loc)
			return
		}
		time.sleep(time.Millisecond)
	}
}

@(test)
no_compiler_stays_behind_after_a_normal_exit :: proc(t: ^testing.T) {
	client, compiler := start_with_hanging_compiler(t)
	stop_server(client)
	expect_group_gone(t, compiler)
}

@(test)
no_compiler_stays_behind_when_the_editor_disappears :: proc(t: ^testing.T) {
	client, compiler := start_with_hanging_compiler(t)
	testkit.disconnect(client)
	expect_group_gone(t, compiler)
}

@(test)
leaving_early_is_not_reported_as_a_problem :: proc(t: ^testing.T) {
	client := start_server(t, "package game\n")
	defer testkit.disconnect(client)
	testkit.install_fake_compiler(client, "exit 0")
	testkit.write_compiler(client, "#!/bin/sh\ncd \"$(dirname \"$0\")\"\necho 1 probe >> started\nsleep 1000\n")
	testkit.change_on_disk(client, "odinls.json", `{"odin_root": "odin"}`)
	testkit.wait_for_compiler_runs(client, 1)
	id := testkit.send_request(client, "shutdown", struct {}{})
	testkit.wait_for_answer(client, id)
	testkit.notify(client, "exit", struct {}{})
	message, arrived := testkit.wait_for_call(client, .Notification, "window/showMessage", 5 * time.Second)
	testing.expectf(t, !arrived, "the user was told: %s", message.params)
}
