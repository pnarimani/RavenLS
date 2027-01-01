#+build darwin, linux
package e2e_tests

import "../testkit"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/posix"
import "core:testing"
import "core:time"

@(private = "file")
start_with_hanging_compiler :: proc(t: ^testing.T, temporary := "/tmp", suffix := "") -> (client: ^testkit.Client, compiler: posix.pid_t) {
	client = testkit.start_with_environment(t, {fmt.tprintf("TMPDIR=%s", temporary)}, "package game\n", suffix)
	testkit.install_fake_compiler(client, "sleep 1000 &\nwait")
	testkit.change_on_disk(client, "ravenls.json5", `{"odin_root": "odin"}`)
	testkit.wait_for_compiler_runs(client, 1)
	testkit.change_document(client, "main.odin", "package game\n\nx := 1\n")
	testkit.wait_for_compiler_runs(client, 2)
	compiler = latest_compiler(client)
	testing.expect(t, posix.killpg(compiler, .NONE) == .OK)
	return
}

@(private = "file")
latest_compiler :: proc(client: ^testkit.Client) -> posix.pid_t {
	runs := testkit.compiler_runs(client)
	number, _, _ := strings.partition(runs[len(runs) - 1], " ")
	pid, _ := strconv.parse_int(number)
	return posix.pid_t(pid)
}

@(private = "file")
kill_group :: proc(t: ^testing.T, group: posix.pid_t, loc := #caller_location) {
	started := time.tick_now()
	for posix.killpg(group, .SIGKILL) == .OK && time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		time.sleep(time.Millisecond)
	}
	expect_group_gone(t, group, loc)
}

@(private = "file")
expect_group_gone :: proc(t: ^testing.T, group: posix.pid_t, loc := #caller_location) {
	started := time.tick_now()
	for posix.killpg(group, .NONE) == .OK {
		if time.tick_since(started) > testkit.ANSWER_TIMEOUT {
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
	testkit.change_on_disk(client, "ravenls.json5", `{"odin_root": "odin"}`)
	testkit.wait_for_compiler_runs(client, 1)
	id := testkit.send_request(client, "shutdown", struct {}{})
	testkit.wait_for_answer(client, id)
	testkit.notify(client, "exit", struct {}{})
	message, arrived := testkit.wait_for_call(client, .Notification, "window/showMessage", testkit.ANSWER_TIMEOUT)
	testing.expectf(t, !arrived, "the user was told: %s", message.params)
}

@(private = "file")
expect_empty :: proc(t: ^testing.T, directory: string, loc := #caller_location) {
	started := time.tick_now()
	for count_entries(directory) > 0 && time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		time.sleep(time.Millisecond)
	}
	testing.expectf(t, count_entries(directory) == 0, "%d temporary directories are left", count_entries(directory), loc = loc)
}

@(private = "file")
count_entries :: proc(directory: string) -> int {
	entries, _ := os.read_all_directory_by_path(directory, context.temp_allocator)
	return len(entries)
}

@(test)
signals_end_the_server_like_an_editor_does :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for signal in ([]posix.Signal{.SIGTERM, .SIGHUP, .SIGINT}) {
		temporary := testkit.create_directory(nil)
		defer testkit.remove_directory(temporary)
		client, compiler := start_with_hanging_compiler(t, temporary)
		defer posix.killpg(compiler, .SIGKILL)
		posix.kill(posix.pid_t(testkit.process_id(client)), signal)
		expect_group_gone(t, compiler)
		testing.expect_value(t, testkit.disconnect(client), 1)
		expect_empty(t, temporary)
	}
}

@(test)
an_editor_that_stops_reading_ends_the_server :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	temporary := testkit.create_directory(nil)
	defer testkit.remove_directory(temporary)
	client, _ := start_with_hanging_compiler(t, temporary, "| dd bs=1 count=4000 2>/dev/null")
	defer testkit.disconnect(client)
	started := time.tick_now()
	for i := 0; count_entries(temporary) > 0 && time.tick_since(started) < testkit.ANSWER_TIMEOUT; i += 1 {
		testkit.change_document(client, "main.odin", fmt.tprintf("package game\n\nx := %s\n", ")" if i % 2 == 0 else "1"))
		time.sleep(5 * time.Millisecond)
	}
	expect_empty(t, temporary)
	expect_ended(client)
	compiler := latest_compiler(client)
	defer posix.killpg(compiler, .SIGKILL)
	expect_group_gone(t, compiler)
}

@(test)
a_new_server_removes_what_a_killed_one_left_behind :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	temporary := testkit.create_directory(nil)
	defer testkit.remove_directory(temporary)
	killed, compiler := start_with_hanging_compiler(t, temporary)
	posix.kill(posix.pid_t(testkit.process_id(killed)), .SIGKILL)
	expect_ended(killed)
	testkit.disconnect(killed)
	kill_group(t, compiler)
	testing.expect_value(t, count_entries(temporary), 1)
	stop_server(testkit.start_with_environment(t, {fmt.tprintf("TMPDIR=%s", temporary)}, "package game\n"))
	expect_empty(t, temporary)
}

@(test)
the_check_waits_for_the_configured_delay :: proc(t: ^testing.T) {
	client := testkit.start_with_environment(t, {"TMPDIR=/tmp"}, "package game\n", "")
	defer stop_server(client)
	testkit.install_fake_compiler(client, "exit 0")
	for delay in ([]int{500, 0}) {
		testkit.change_on_disk(client, "ravenls.json5", fmt.tprintf(`{{"odin_root": "odin", "check_delay": %d}}`, delay))
		expect_no_diagnostics(client, testkit.code_at(client, "main.odin"))
		shortest := max(time.Duration)
		for i in 0 ..< 5 {
			runs := len(testkit.compiler_runs(client))
			code := fmt.tprintf("package game\n\nx := %d\ny :: proc( {{\n", delay + i)
			edited := time.tick_now()
			testkit.change_document(client, "main.odin", code)
			testkit.wait_for_compiler_runs(client, runs + 1)
			shortest = min(shortest, time.tick_since(edited))
			time.sleep(20 * time.Millisecond)
		}
		testing.expectf(t, (shortest >= 500 * time.Millisecond) == (delay == 500), "a check starts after %v with a delay of %d ms", shortest, delay)
	}
}
