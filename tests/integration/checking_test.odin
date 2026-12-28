#+build darwin, linux
package integration_tests

import "../../src/compiler"
import "../../src/machine"
import "../../src/service"
import "../../src/snapshot"
import "../../src/cancellation"
import "../../src/services/checking"
import "../../src/lsp"
import "../../src/workspace"
import "../testkit"
import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:sys/posix"
import "core:testing"
import "core:time"

@(private = "file")
HANGING :: "sleep 1000"

@(private = "file")
open_with_compiler :: proc(t: ^testing.T, script: string, code := "package game\n", help := testkit.NEW_COMPILER_HELP, allocator := runtime.Allocator{}, reader := machine.Reader{}, loc := #caller_location) -> ^testkit.Client {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(code)
	options := testkit.default_options()
	options.reader = reader
	options.services = {checking.SERVICE}
	if allocator.procedure != nil {
		options.allocator = allocator
	}
	client := testkit.connect_in_process(t, files, options)
	testkit.install_fake_compiler(client, script, help)
	testkit.initialize(client, options, loc)
	testkit.open_document(client, files[0].path, files[0].source.text)
	return client
}

@(private = "file")
process_of :: proc(run: string) -> posix.pid_t {
	number, _, _ := strings.partition(run, " ")
	pid, _ := strconv.parse_int(number)
	return posix.pid_t(pid)
}

@(private = "file")
expect_group_gone :: proc(t: ^testing.T, group: posix.pid_t, loc := #caller_location) {
	started := time.tick_now()
	for posix.killpg(group, .NONE) == .OK && time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		time.sleep(time.Millisecond)
	}
	testing.expect(t, posix.killpg(group, .NONE) != .OK, "a compiler is still running", loc = loc)
}

@(private = "file")
running_compilers :: proc(client: ^testkit.Client) -> (count: int) {
	for run in testkit.compiler_runs(client) {
		if posix.kill(process_of(run), .NONE) == .OK {
			count += 1
		}
	}
	return
}

@(private = "file")
expect_messages :: proc(client: ^testkit.Client, expected: ..string, loc := #caller_location) {
	for text in expected {
		message, arrived := testkit.wait_for_call(client, .Notification, "window/showMessage")
		if testing.expectf(client.t, arrived, "nobody said %q", text, loc = loc) {
			testing.expectf(client.t, strings.contains(message.params, text), "%q does not contain %q", message.params, text, loc = loc)
		}
	}
	message, arrived := testkit.wait_for_call(client, .Notification, "window/showMessage", testkit.QUIET_TIME)
	testing.expectf(client.t, !arrived, "one message too many: %s", message.params, loc = loc)
}

@(private = "file")
type_and_wait :: proc(client: ^testkit.Client, code: string, loc := #caller_location) {
	testkit.change_document(client, "main.odin", code)
	expect_no_diagnostics(client, code, loc = loc)
}

@(private = "file")
wait_until_received :: proc(client: ^testkit.Client, loc := #caller_location) {
	id := testkit.send_request(client, "test/noSuchMethod", struct {}{})
	_, answered := testkit.wait_for_answer(client, id)
	testing.expect(client.t, answered, "the server did not answer", loc = loc)
}

@(test)
a_file_opened_meanwhile_is_checked_before_the_rest_of_the_workspace :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "while [ ! -e opened ]; do sleep 0.01; done", `
=== main.odin
package game
=== menu/menu.odin
package menu
=== zoo/zoo.odin
package zoo

import ".."
`)
	defer testkit.disconnect(client)
	testkit.wait_for_compiler_runs(client, 1)
	testkit.change_document(client, "main.odin", "package game\n\nx := 1\n")
	testkit.wait_for_compiler_runs(client, 2)
	testkit.open_document(client, "menu/menu.odin", "package menu\n")
	testkit.save_document(client, "menu/menu.odin")
	wait_until_received(client)
	testkit.write_file(client.directory, "odin/opened", "")
	runs: []string
	started := time.tick_now()
	for len(runs) == 0 || !strings.contains(runs[len(runs) - 1], "/zoo ") {
		if !testing.expect(t, time.tick_since(started) < testkit.ANSWER_TIMEOUT, "the importer was not checked") {
			return
		}
		time.sleep(time.Millisecond)
		runs = testkit.compiler_runs(client)
	}
	testing.expect_value(t, len(runs), 4)
	testing.expect(t, len(runs) > 2 && strings.contains(runs[2], "/menu "))
}

@(test)
a_newer_edit_replaces_the_running_check :: proc(t: ^testing.T) {
	client := open_with_compiler(t, HANGING)
	defer testkit.disconnect(client)
	testkit.wait_for_compiler_runs(client, 1)
	for i in 1 ..= 4 {
		testkit.change_document(client, "main.odin", fmt.tprintf("package game\n\nx := %d\n", i))
		testkit.wait_for_compiler_runs(client, i + 1)
		testing.expect_value(t, running_compilers(client), 1)
	}
	testkit.replace_fake_compiler(client, "exit 0")
	type_and_wait(client, "package game\n\nx := 5\n")
	testing.expect_value(t, running_compilers(client), 0)
}

@(test)
no_compiler_outlives_the_server :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "sleep 1000 &\nwait")
	testkit.wait_for_compiler_runs(client, 1)
	compiler := process_of(testkit.compiler_runs(client)[0])
	started := time.tick_now()
	testkit.disconnect(client)
	testing.expect(t, time.tick_since(started) < testkit.ANSWER_TIMEOUT)
	testing.expect(t, posix.kill(compiler, .NONE) != .OK)
	expect_group_gone(t, compiler)
}

@(test)
new_settings_restart_the_check :: proc(t: ^testing.T) {
	client := open_with_compiler(t, HANGING)
	defer testkit.disconnect(client)
	testkit.wait_for_compiler_runs(client, 1)
	testkit.change_on_disk(client, "ravenls.json", `{"odin_root": "odin", "check_flags": ["-vet"]}`)
	testkit.wait_for_compiler_runs(client, 2)
	testing.expect_value(t, running_compilers(client), 1)
	testing.expect(t, strings.contains(testkit.compiler_runs(client)[1], "-vet"))
}

@(test)
the_user_hears_once_about_ignored_flags :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0")
	defer testkit.disconnect(client)
	testkit.change_on_disk(client, "ravenls.json", `{"odin_root": "odin", "check_flags": ["-help", "-vet", "-show-timings"]}`)
	type_and_wait(client, "package game\n\nx := 1\n")
	type_and_wait(client, "package game\n\nx := 2\n")
	expect_messages(client, "-help, -show-timings")
	runs := testkit.compiler_runs(client)
	testing.expect(t, strings.contains(runs[len(runs) - 1], "-vet"))
	testing.expect(t, !strings.contains(runs[len(runs) - 1], "-help"))
}

@(test)
nothing_runs_when_nothing_changed :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0")
	defer testkit.disconnect(client)
	type_and_wait(client, "package game\n\nx := 1\n")
	count := len(testkit.compiler_runs(client))
	testkit.save_document(client, "main.odin")
	testkit.change_document(client, "main.odin", "package game\n\nx := 1\n")
	testkit.change_on_disk(client, "main.odin", "package game\n\nx := 1\n")
	testkit.open_document(client, "main.odin", "package game\n\nx := 1\n")
	time.sleep(2 * checking.TYPING_PAUSE)
	testing.expect_value(t, len(testkit.compiler_runs(client)), count)
}

@(test)
an_edit_and_its_undo_in_one_message_publish_the_new_version :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0")
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, "package game\n")
	runs := len(testkit.compiler_runs(client))
	testkit.change_document(client, "main.odin", "package game\n")
	expect_no_diagnostics(client, "package game\n")
	testing.expect_value(t, len(testkit.compiler_runs(client)), runs)
}

@(test)
an_undo_does_not_bring_back_errors_that_the_compiler_refuted :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0", "package game\n\nx := )\n")
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, "package game\n\nx := )\n")
	testkit.change_document(client, "main.odin", "package game\n\nx := )\n")
	expect_no_diagnostics(client, "package game\n\nx := )\n")
}

@(test)
an_empty_file_is_checked_like_any_other :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0", "\n=== main.odin\npackage game\n=== empty.odin\n")
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, "package game\n")
	testkit.open_document(client, "new.odin", "")
	type_and_wait(client, "package game\n\nx := 1\n")
	testing.expect(t, "new.odin" in client.diagnostics, "nothing was published about the empty file")
}

@(test)
fast_typing_starts_one_check :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0")
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, "package game\n")
	testing.expect_value(t, len(testkit.compiler_runs(client)), 1)
	started := time.tick_now()
	for i in 0 ..< 200 {
		testkit.change_document(client, "main.odin", fmt.tprintf("package game\n\nx := %d\n", i))
	}
	wait_until_received(client)
	wait_until_received(client)
	possible_pauses := int(time.tick_since(started) / checking.TYPING_PAUSE)
	expect_no_diagnostics(client, "package game\n\nx := 199\n")
	runs := len(testkit.compiler_runs(client)) - 1
	testing.expectf(t, runs >= 1 && runs <= 1 + possible_pauses, "%d checks with at most %d pauses", runs, possible_pauses)
}

@(test)
the_compiler_waits_until_typing_pauses :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0")
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, "package game\n")
	for i in 0 ..< 5 {
		runs := len(testkit.compiler_runs(client))
		edited := time.tick_now()
		testkit.change_document(client, "main.odin", fmt.tprintf("package game\n\nx := %d\n", i))
		testkit.wait_for_compiler_runs(client, runs + 1)
		testing.expect(t, time.tick_since(edited) >= checking.TYPING_PAUSE)
		expect_no_diagnostics(client, fmt.tprintf("package game\n\nx := %d\n", i))
	}
}

@(private = "file")
simulate :: proc(reading: ^machine.Reading) -> machine.Reader {
	return {reading, proc(data: rawptr) -> machine.Reading {return (^machine.Reading)(data)^}, time.Second}
}

@(private = "file")
shortest_time_to_a_check :: proc(t: ^testing.T, client: ^testkit.Client) -> time.Duration {
	expect_no_diagnostics(client, "package game\n")
	shortest := max(time.Duration)
	for i in 0 ..< 8 {
		runs := len(testkit.compiler_runs(client))
		edited := time.tick_now()
		testkit.change_document(client, "main.odin", fmt.tprintf("package game\n\nx := %d\n", i))
		testkit.wait_for_compiler_runs(client, runs + 1)
		shortest = min(shortest, time.tick_since(edited))
		expect_no_diagnostics(client, fmt.tprintf("package game\n\nx := %d\n", i))
	}
	return shortest
}

@(test)
the_compiler_waits_for_less_time_while_plugged_in :: proc(t: ^testing.T) {
	reading := machine.Reading{32 << 30, .Plenty, .Plugged_In}
	client := open_with_compiler(t, "exit 0", reader = simulate(&reading))
	defer testkit.disconnect(client)
	shortest := shortest_time_to_a_check(t, client)
	testing.expectf(t, shortest >= checking.PLUGGED_IN_PAUSE && shortest < checking.TYPING_PAUSE, "a check starts after %v", shortest)
}

@(test)
a_configured_delay_wins_over_the_power_and_changes_at_once :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	reading := machine.Reading{32 << 30, .Plenty, .Plugged_In}
	client := open_with_compiler(t, "exit 0", reader = simulate(&reading))
	defer testkit.disconnect(client)
	config, _ := strings.replace(testkit.read_file(client.directory, "ravenls.json"), "{", "{\"check_delay\": 400, ", 1)
	testkit.change_on_disk(client, "ravenls.json", config)
	shortest := shortest_time_to_a_check(t, client)
	testing.expectf(t, shortest >= 400 * time.Millisecond, "a check starts after %v", shortest)
}

@(test)
a_crash_is_mentioned_once_and_keeps_the_last_errors :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nx := <error: Undeclared name|y|>\n"
	client := open_with_compiler(t, "exit 0", "package game\n\nx := y\n")
	defer testkit.disconnect(client)
	testkit.replace_fake_compiler(client, testkit.compiler_error(client, "main.odin", code, "Undeclared name: y"))
	testkit.change_document(client, "main.odin", "package game\n\nx := y \n")
	expect_diagnostics(client, "package game\n\nx := <error: Undeclared name|y|> \n")
	testkit.replace_fake_compiler(client, "kill -SEGV $$")
	for i in 0 ..< 3 {
		edited := strings.concatenate({"package game\n\nx := <error: Undeclared name|y|> \n", strings.repeat("\n", i + 1, context.temp_allocator)}, context.temp_allocator)
		marked, _ := testkit.parse_markers(edited)
		testkit.change_document(client, "main.odin", marked.text)
		expect_diagnostics(client, edited)
	}
	expect_messages(client, "crashed")
	testkit.replace_fake_compiler(client, "exit 0")
	type_and_wait(client, "package game\n\nx := y\n")
}

@(test)
nonsense_from_the_compiler_is_mentioned_once :: proc(t: ^testing.T) {
	cases := []struct {script, message: string}{
		{"echo 'Unknown flag: -nonsense'; exit 1", "Unknown flag: -nonsense"},
		{"printf '{\\n\"errors\": [{'; exit 1", "unexpected"},
		{"exit 1", "nothing at all"},
	}
	for c in cases {
		client := open_with_compiler(t, c.script)
		defer testkit.disconnect(client)
		for i in 0 ..< 3 {
			type_and_wait(client, fmt.tprintf("package game\n\nx := %d\n", i))
		}
		expect_messages(client, c.message)
	}
}

@(test)
an_old_compiler_checks_saved_code :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0", help = testkit.OLD_COMPILER_HELP)
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, "package game\n")
	runs := len(testkit.compiler_runs(client))
	testkit.replace_fake_compiler(client, testkit.compiler_error(client, "main.odin", "package game\n\nx := <error|y|>\n", "Undeclared name: y"), testkit.OLD_COMPILER_HELP)
	testkit.change_document(client, "main.odin", "package game\n\nx := y\n")
	expect_no_diagnostics(client, "package game\n\nx := y\n")
	testing.expect_value(t, len(testkit.compiler_runs(client)), runs)
	testkit.save_document(client, "main.odin")
	expect_diagnostics(client, "package game\n\nx := <error: Undeclared name|y|>\n")
	testkit.change_document(client, "main.odin", "package game\n\n\nx := y\n")
	expect_diagnostics(client, "package game\n\n\nx := <error: Undeclared name|y|>\n")
	for run in testkit.compiler_runs(client) {
		testing.expect(t, !strings.contains(run, "-overlay"))
	}
	expect_messages(client, "too old")
}

@(test)
a_compiler_without_a_report_is_too_old :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0", help = "\t-vet\n")
	defer testkit.disconnect(client)
	type_and_wait(client, "package game\n\nx := 1\n")
	expect_messages(client, "update Odin")
	testing.expect_value(t, len(testkit.compiler_runs(client)), 0)
}

@(test)
a_linked_compiler_is_found :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_with_compiler(t, HANGING)
	defer testkit.disconnect(client)
	testkit.wait_for_compiler_runs(client, 1)
	installed := testkit.path_in(client.directory, "odin/odin")
	elsewhere := testkit.path_in(client.directory, "odin/odin-2026")
	testing.expect_value(t, os.rename(installed, elsewhere), nil)
	testing.expect_value(t, testkit.create_link(elsewhere, installed), nil)
	testkit.change_document(client, "main.odin", "package game\n\nx := 1\n")
	testkit.wait_for_compiler_runs(client, 2)
}

@(test)
errors_appear_once_the_compiler_is_updated :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0", help = "\t-vet\n")
	defer testkit.disconnect(client)
	type_and_wait(client, "package game\n\nx := 1\n")
	testkit.replace_fake_compiler(client, testkit.compiler_error(client, "main.odin", "package game\n\nx := <error|y|>\n", "Undeclared name: y"))
	testkit.change_document(client, "main.odin", "package game\n\nx := y\n")
	expect_diagnostics(client, "package game\n\nx := <error: Undeclared name|y|>\n")
}

@(private = "file")
UNDECLARED :: "package game\n\nx := <error: Undeclared name: y|y|>\n"

@(private = "file")
expect_undeclared_name :: proc(client: ^testkit.Client, loc := #caller_location) {
	testkit.replace_fake_compiler(client, testkit.compiler_error(client, "main.odin", UNDECLARED, "Undeclared name: y"))
	testkit.change_document(client, "main.odin", "package game\n\nx := y\n")
	expect_diagnostics(client, UNDECLARED, loc = loc)
}

@(test)
a_refused_command_line_clears_the_errors :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0")
	defer testkit.disconnect(client)
	expect_undeclared_name(client)
	testkit.replace_fake_compiler(client, "echo 'Unknown flag: -nonsense'; exit 1")
	type_and_wait(client, "package game\n\nx := y\n\n")
}

@(test)
a_compiler_that_cannot_be_started_clears_the_errors :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0")
	defer testkit.disconnect(client)
	expect_undeclared_name(client)
	_ = os.change_mode(testkit.path_in(client.directory, "odin/odin", context.temp_allocator), {.Read_User, .Write_User})
	type_and_wait(client, "package game\n\nx := y\n\n")
	expect_messages(client, "was not found")
}

@(test)
a_compiler_that_hangs_over_its_help_ends_with_the_server :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0")
	expect_no_diagnostics(client, "package game\n")
	runs := len(testkit.compiler_runs(client))
	testkit.write_compiler(client, "#!/bin/sh\ncd \"$(dirname \"$0\")\"\necho \"$$ $*\" >> started\nsleep 1000 &\nwait\n")
	testkit.change_document(client, "main.odin", "package game\n\nx := 1\n")
	testkit.wait_for_compiler_runs(client, runs + 1)
	started := testkit.compiler_runs(client)[runs]
	testing.expect(t, strings.has_suffix(started, "help check"))
	began := time.tick_now()
	testkit.disconnect(client)
	testing.expect(t, time.tick_since(began) < 15 * time.Second)
	expect_group_gone(t, process_of(started))
}

@(test)
a_result_for_a_file_that_changed_meanwhile_is_not_used :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "sleep 1000", "\n=== main.odin\npackage game\n=== other.odin\npackage game\n\nx := y\n")
	defer testkit.disconnect(client)
	testkit.wait_for_compiler_runs(client, 1)
	outdated := testkit.compiler_error(client, "other.odin", UNDECLARED, "Undeclared name: y")
	testkit.replace_fake_compiler(client, fmt.tprintf("if [ -e changed ]; then exit 0; fi\ntouch changed\nprintf 'package game\\n\\nlonger_name := 1\\n' > ../other.odin\n%s", outdated))
	type_and_wait(client, "package game\n\nz := 1\n")
	testing.expect_value(t, len(testkit.compiler_runs(client)), 3)
	testing.expect(t, "other.odin" not_in client.diagnostics, "the outdated error was shown")
}

@(test)
closing_a_file_stops_its_check_and_forgets_its_text :: proc(t: ^testing.T) {
	client := open_with_compiler(t, HANGING)
	defer testkit.disconnect(client)
	testkit.wait_for_compiler_runs(client, 1)
	testkit.change_document(client, "main.odin", "package game\n\nx := )\n")
	expect_diagnostics(client, "package game\n\nx := <error|)|>\n")
	testkit.wait_for_compiler_runs(client, 2)
	testkit.close_document(client, "main.odin")
	started := time.tick_now()
	for running_compilers(client) > 0 && time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		time.sleep(time.Millisecond)
	}
	testing.expect_value(t, running_compilers(client), 0)
	expect_no_diagnostics(client, "package game\n\nx := )\n")
}

@(private = "file")
create_library :: proc(client: ^testkit.Client) -> (directory: string) {
	context.allocator = context.temp_allocator
	directory = workspace.canonical_path(testkit.create_directory(nil))
	testkit.write_file(directory, "lib.odin", "package lib\n\nx := y\n")
	testkit.change_on_disk(client, "ravenls.json", fmt.tprintf(`{{"odin_root": "odin", "collections": {{"mine": "%s"}}}}`, directory))
	return
}

@(test)
errors_in_a_library_are_shown_but_its_warnings_are_not :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0")
	defer testkit.disconnect(client)
	directory := create_library(client)
	defer testkit.remove_directory(directory)
	path := testkit.path_in(directory, "lib.odin", context.temp_allocator)
	LIBRARY :: "package lib\n\nx := <error: Undeclared name: y|y|>\n"
	script := testkit.compiler_error(client, fmt.tprintf("../%s/lib.odin", os.base(directory)), LIBRARY, "Undeclared name: y")
	warning, is_replaced := strings.replace(script, "\"type\": \"error\"", "\"type\": \"warning\"", 1, context.temp_allocator)
	testing.expect(t, is_replaced)
	testkit.replace_fake_compiler(client, warning)
	type_and_wait(client, "package game\n\nz := 1\n")
	testing.expect(t, path not_in client.diagnostics, "the warning is shown")
	testkit.replace_fake_compiler(client, script)
	type_and_wait(client, "package game\n\nz := 2\n")
	expect_diagnostics(client, fmt.tprintf("\n=== %s\n%s", path, LIBRARY))
}

@(test)
a_file_for_another_target_keeps_its_syntax_errors :: proc(t: ^testing.T) {
	OTHER :: "main_windows.odin" when ODIN_OS != .Windows else "main_linux.odin"
	client := open_with_compiler(t, "exit 0", "\n=== main.odin\npackage game\n=== " + OTHER + "\npackage game\n")
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, "package game\n")
	testkit.open_document(client, OTHER, "package game\n\nx := )\n")
	type_and_wait(client, "package game\n\nz := 1\n")
	expect_diagnostics(client, "\n=== " + OTHER + "\n<hint: not compiled for|package game\n\nx := <error|)|>|>\n")
}

@(test)
a_list_that_was_cut_does_not_clear_other_files :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0", "\n=== main.odin\npackage game\n=== other.odin\npackage game\n\nx := y\n")
	defer testkit.disconnect(client)
	testkit.change_on_disk(client, "ravenls.json", `{"odin_root": "odin", "check_flags": ["-max-error-count:2"]}`)
	expect_no_diagnostics(client, "package game\n")
	testkit.replace_fake_compiler(client, testkit.compiler_error(client, "other.odin", UNDECLARED, "Undeclared name: y"))
	testkit.change_document(client, "main.odin", "package game\n\nz := )\n")
	expect_diagnostics(client, "\n=== other.odin\n" + UNDECLARED)
	for testkit.receive_diagnostics(client, testkit.QUIET_TIME) {}
	expect_diagnostics(client, "package game\n\nz := <error|)|>\n")
}

@(test)
an_open_library_file_is_checked_once_it_belongs_to_the_project :: proc(t: ^testing.T) {
	client := open_with_compiler(t, "exit 0")
	defer testkit.disconnect(client)
	directory := create_library(client)
	defer testkit.remove_directory(directory)
	uri := fmt.tprintf("file://%s/lib.odin", directory)
	testkit.notify(client, "textDocument/didOpen", lsp.Did_Open_Params{{uri, "odin", 1, "package lib\n\nx := y\n"}})
	type_and_wait(client, "package game\n\nz := 1\n")
	was_checked :: proc(client: ^testkit.Client, directory: string) -> bool {
		for run in testkit.compiler_runs(client) {
			if strings.contains(run, fmt.tprintf(" %s ", directory)) {
				return true
			}
		}
		return false
	}
	testing.expect(t, !was_checked(client, directory))
	testkit.change_on_disk(client, "ravenls.json", `{"odin_root": "odin"}`)
	started := time.tick_now()
	for !was_checked(client, directory) && time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		time.sleep(time.Millisecond)
	}
	testing.expect(t, was_checked(client, directory))
}

@(test)
a_session_gives_back_all_its_memory :: proc(t: ^testing.T) {
	tracker: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracker, runtime.heap_allocator(), runtime.heap_allocator())
	defer mem.tracking_allocator_destroy(&tracker)
	client := open_with_compiler(t, "exit 0", "\n=== main.odin\npackage game\n\nimport \"tools\"\n\nx := y\n=== tools/tools.odin\npackage tools\n", allocator = mem.tracking_allocator(&tracker))
	expect_no_diagnostics(client, "package game\n\nimport \"tools\"\n\nx := y\n")
	marked := "package game\n\nimport \"tools\"\n\nx := <error|y|>\n\n"
	testkit.replace_fake_compiler(client, testkit.compiler_error(client, "main.odin", marked, "Undeclared name: y\n\tat main"))
	for code in ([]string{"package game\n\nimport \"tools\"\n\nx := )\n", "package game\n\nimport \"tools\"\n\nx := y\n\n"}) {
		testkit.change_document(client, "main.odin", code)
		time.sleep(checking.TYPING_PAUSE / 2)
	}
	expect_diagnostics(client, "package game\n\nimport \"tools\"\n\nx := <error: Undeclared name|y|>\n\n")
	testkit.change_on_disk(client, "ravenls.json", `{"odin_root": "odin", "check_flags": ["-vet"]}`)
	testkit.change_on_disk(client, "tools/tools.odin", "package tools\n\nz := 1\n")
	testkit.change_document(client, "main.odin", "package game\n\nx := (\n")
	testkit.close_document(client, "main.odin")
	testkit.open_document(client, "tools/tools.odin", "package tools\n\nz := 2\n")
	testkit.wait_for_compiler_runs(client, 3)
	testkit.disconnect(client)
	testing.expect_value(t, len(tracker.allocation_map), 0)
	testing.expect_value(t, len(tracker.bad_free_array), 0)
	for _, leak in tracker.allocation_map {
		testing.expectf(t, false, "%v leaked %d bytes", leak.location, leak.size)
	}
}

@(test)
memory_does_not_grow_over_thousands_of_edits :: proc(t: ^testing.T) {
	EDITS :: 5_000
	tracker: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracker, runtime.heap_allocator(), runtime.heap_allocator())
	defer mem.tracking_allocator_destroy(&tracker)
	client := open_with_compiler(t, "exit 0", allocator = mem.tracking_allocator(&tracker))
	defer testkit.disconnect(client)
	early: i64
	for i in 0 ..= EDITS {
		problem := " )" if i % 3 == 0 else ""
		testkit.change_document(client, "main.odin", fmt.tprintf("package game\n\nx := %04d%s\n", i, problem))
		if i == EDITS / 10 || i == EDITS {
			code := fmt.tprintf("package game\n\ny := %d\n", i)
			type_and_wait(client, code)
			sync.guard(&tracker.mutex)
			if i < EDITS {
				early = tracker.current_memory_allocated
			} else {
				testing.expectf(t, tracker.current_memory_allocated < early + 64 << 10, "grew from %d to %d bytes", early, tracker.current_memory_allocated)
			}
		}
		if i % 100 == 0 {
			wait_until_received(client)
			free_all(context.temp_allocator)
		}
	}
}

@(test)
a_missing_folder_is_shown_in_every_file_that_imports_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_with_compiler(t, "exit 0", `
=== app/main.odin
package app

import "../game"
import "../mat"
=== game/player.odin
package game

import "../mat"
`)
	defer testkit.disconnect(client)
	testkit.replace_fake_compiler(client, testkit.compiler_error(client, "game/player.odin", "package game\n\n<error|import \"../mat\"|>\n", "Syntax Error: Path does not exist: ../mat"))
	testkit.change_document(client, "app/main.odin", "package app\n\nimport \"../game\"\nimport \"../mat\" \n")
	expect_diagnostics(client, `
=== app/main.odin
package app

import "../game"
<error: Path does not exist: ../mat|import "../mat"|> 
=== game/player.odin
package game

<error: Path does not exist: ../mat|import "../mat"|>
`)
}

@(private = "file")
GENERIC_PROJECT :: `
=== main.odin
package game
=== lib/lib.odin
package lib

f :: proc(a: $T) {
	missing = 1
}
=== use/use.odin
package use

import "../lib"

g :: proc() {
	lib.f(1)
}
=== other/other.odin
package other

import "../lib"
`

@(private = "file")
error_in_generic_code :: proc(client: ^testkit.Client) -> string {
	context.allocator = context.temp_allocator
	code := "package lib\n\nf :: proc(a: $T) {\n\tmissing = 1\n}\n"
	generic := workspace.canonical_path(testkit.path_in(client.directory, "lib/lib.odin"))
	caller := workspace.canonical_path(testkit.path_in(client.directory, "use/use.odin"))
	call := fmt.tprintf("\t%s(6:2) instantiated as 'f($T=int)'", caller)
	return fmt.tprintf(
		"case \"$*\" in */use\\ *) ;; *) exit 0 ;; esac\nif [ -e fixed ]; then exit 0; fi\ncat <<'END'\n{{\n\"error_count\": 1, \"errors\": [{{\"type\": \"error\", \"pos\": {{\"file\": %q, \"offset\": %d, \"line\": 4, \"column\": 2, \"end_column\": 9}}, \"msgs\": [\"Undeclared name: missing\", %q]}}]}}\nEND\nexit 1",
		generic,
		strings.index(code, "missing"),
		call,
	)
}

@(test)
an_error_in_generic_code_outlives_checks_of_packages_that_do_not_call_it :: proc(t: ^testing.T) {
	SHOWN :: "\n=== lib/lib.odin\npackage lib\n\nf :: proc(a: $T) {\n\t<error: Undeclared name: missing|missing|> = 1\n}\n"
	client := open_with_compiler(t, "exit 0", GENERIC_PROJECT)
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, "package game\n")
	testkit.replace_fake_compiler(client, error_in_generic_code(client))
	testkit.open_document(client, "lib/lib.odin", "package lib\n\nf :: proc(a: $T) {\n\tmissing = 1\n}\n")
	testkit.change_document(client, "lib/lib.odin", "package lib\n\nf :: proc(a: $T) {\n\tmissing = 1\n}\n\n")
	expect_diagnostics(client, SHOWN)

	runs := len(testkit.compiler_runs(client))
	testkit.open_document(client, "other/other.odin", "package other\n\nimport \"../lib\"\n")
	testkit.change_document(client, "other/other.odin", "package other\n\nimport \"../lib\"\n\n")
	testkit.wait_for_compiler_runs(client, runs + 1)
	for testkit.receive_diagnostics(client, testkit.QUIET_TIME) {}
	expect_diagnostics(client, SHOWN)

	testkit.write_file(client.directory, "odin/fixed", "")
	testkit.open_document(client, "use/use.odin", "package use\n\nimport \"../lib\"\n\ng :: proc() {\n\tlib.f(1)\n}\n")
	testkit.change_document(client, "use/use.odin", "package use\n\nimport \"../lib\"\n\ng :: proc() {}\n")
	expect_no_diagnostics(client, "\n=== lib/lib.odin\npackage lib\n\nf :: proc(a: $T) {\n\tmissing = 1\n}\n\n")
}

@(test)
checks_of_many_importers_run_side_by_side :: proc(t: ^testing.T) {
	testing.expect_value(t, most_checks_at_once(t, .Plenty), 2)
}

@(test)
checks_of_many_importers_run_one_by_one_while_memory_is_low :: proc(t: ^testing.T) {
	testing.expect_value(t, most_checks_at_once(t, .Low), 1)
}

@(private = "file")
most_checks_at_once :: proc(t: ^testing.T, pressure: machine.Pressure) -> (most: int) {
	context.allocator = context.temp_allocator
	source := strings.builder_make()
	strings.write_string(&source, "\n=== main.odin\npackage game\n=== lib/lib.odin\npackage lib\n")
	for i in 0 ..< 2 * compiler.MAX_PACKAGES_PER_CHECK {
		fmt.sbprintf(&source, "=== a_%d/a.odin\npackage a_%d\n\nimport \"../lib\"\n", i, i)
	}
	reading := machine.Reading{32 << 30, pressure, .Battery}
	client := open_with_compiler(t, "exit 0", strings.to_string(source), reader = simulate(&reading))
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, "package game\n")
	runs := len(testkit.compiler_runs(client))
	testkit.replace_fake_compiler(client, "mkdir at.$$\nsleep 0.5\nls -d at.* | wc -l >> together\nsleep 0.5\nrmdir at.$$")
	testkit.open_document(client, "lib/lib.odin", "package lib\n")
	testkit.change_document(client, "lib/lib.odin", "package lib\n\nx := 1\n")
	testkit.wait_for_compiler_runs(client, runs + 3)
	started := time.tick_now()
	finished := 0
	for finished < 3 && time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		finished = 0
		rest := strings.trim_space(testkit.read_file(client.directory, "odin/together"))
		for line in strings.split_lines_iterator(&rest) {
			count, _ := strconv.parse_int(strings.trim_space(line))
			most = max(most, count)
			finished += 1
		}
		time.sleep(10 * time.Millisecond)
	}
	return
}

@(test)
an_edit_lets_a_compiler_that_is_nearly_done_finish :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_with_compiler(t, "sleep 1; echo $$ >> finished")
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, "package game\n")
	testkit.change_document(client, "main.odin", "package game\n\nx := 1\n")
	testkit.wait_for_compiler_runs(client, 2)
	nearly_done := process_of(testkit.compiler_runs(client)[1])

	time.sleep(700 * time.Millisecond)
	testkit.change_document(client, "main.odin", "package game\n\nx := 2\n")
	testkit.wait_for_compiler_runs(client, 3)

	finished := testkit.read_file(client.directory, "odin/finished")
	testing.expectf(t, strings.contains(finished, fmt.tprintf("%d", nearly_done)), "compiler %d was stopped: %s", nearly_done, finished)
	expect_no_diagnostics(client, "package game\n\nx := 2\n")
}

@(test)
a_folder_that_was_renamed_takes_its_problems_with_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_with_compiler(t, "exit 0", `
=== main.odin
package game

import "lib"
=== lib/lib.odin
package lib
`)
	defer testkit.disconnect(client)
	broken := "package lib\n\n<error: Broken|x := 1|>\n"
	reported := testkit.compiler_error(client, "lib/lib.odin", broken, "Broken")
	testkit.replace_fake_compiler(client, fmt.tprintf("if [ -e ../lib/lib.odin ]; then\n%s\nfi", reported))
	testkit.change_on_disk(client, "lib/lib.odin", "package lib\n\nx := 1\n")
	testkit.expect_diagnostics(client, "\n=== lib/lib.odin\npackage lib\n\n<error: Broken|x := 1|>\n")

	testing.expect_value(t, os.rename(testkit.path_in(client.directory, "lib"), testkit.path_in(client.directory, "moved")), nil)
	testkit.tell_changed_on_disk(client, "lib")
	testkit.tell_changed_on_disk(client, "moved")

	testkit.expect_no_diagnostics(client, "\n=== lib/lib.odin\npackage lib\n\nx := 1\n")
}

@(private = "file")
Greyed_Files :: struct {
	mutex:    sync.Mutex,
	original: proc(host: ^service.Host, view: ^snapshot.View, path: string, stop: ^cancellation.Token, allocator: runtime.Allocator) -> service.Inactive_Code,
	paths:    [dynamic]string,
}

@(private = "file")
greyed_files: Greyed_Files

@(private = "file")
counting_greyed_files :: proc() -> service.Service {
	return {name = "counting", start = proc(host: ^service.Host) -> rawptr {
		sync.guard(&greyed_files.mutex)
		greyed_files.original = host.procedures.inactive_code
		host.procedures.inactive_code = proc(host: ^service.Host, view: ^snapshot.View, path: string, stop: ^cancellation.Token, allocator: runtime.Allocator) -> service.Inactive_Code {
			original := greyed_files.original
			{
				sync.guard(&greyed_files.mutex)
				append(&greyed_files.paths, strings.clone(path, runtime.heap_allocator()))
			}
			return original(host, view, path, stop, allocator)
		}
		return nil
	}, stop = proc(data: rawptr) {}}
}

@(private = "file")
times_greyed :: proc(path: string) -> (count: int) {
	sync.guard(&greyed_files.mutex)
	for greyed in greyed_files.paths {
		if greyed == path {
			count += 1
		}
	}
	return
}

@(test)
a_save_that_changes_nothing_does_not_grey_again :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("\n=== main.odin\npackage game\n=== other.odin\npackage game\n")
	options := testkit.default_options()
	options.services = {counting_greyed_files(), checking.SERVICE}
	client := testkit.connect_in_process(t, files, options)
	defer testkit.disconnect(client)
	testkit.install_fake_compiler(client, "exit 0")
	testkit.initialize(client, options)
	testkit.open_document(client, "main.odin", "package game\n")
	testkit.open_document(client, "other.odin", "package game\n")
	main := workspace.canonical_path(testkit.path_in(client.directory, "main.odin"))
	testkit.expect_no_diagnostics(client, "=== main.odin\npackage game\n=== other.odin\npackage game\n")
	time.sleep(testkit.QUIET_TIME)
	before := times_greyed(main)
	testing.expect(t, before > 0, "nothing was greyed")

	saved := lsp.Text_Document_Params{{testkit.uri_in(client, "other.odin")}}
	testkit.notify(client, "textDocument/didSave", saved)
	wait_until_received(client)
	time.sleep(testkit.QUIET_TIME)
	before = times_greyed(main)
	testkit.notify(client, "textDocument/didSave", saved)
	wait_until_received(client)
	time.sleep(testkit.QUIET_TIME)

	testing.expect_value(t, times_greyed(main), before)
}

@(test)
a_compiler_that_runs_far_longer_than_before_is_stopped_by_an_edit :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_with_compiler(t, "if [ -e slow ]; then sleep 30; fi")
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, "package game\n")
	testkit.write_file(client.directory, "odin/slow", "")
	testkit.change_document(client, "main.odin", "package game\n\nx := 1\n")
	testkit.wait_for_compiler_runs(client, 2)

	time.sleep(time.Second)
	edited := time.tick_now()
	testkit.change_document(client, "main.odin", "package game\n\nx := 2\n")

	testkit.wait_for_compiler_runs(client, 3)
	testing.expectf(t, time.tick_since(edited) < 10 * time.Second, "the next check started after %v", time.tick_since(edited))
}

@(test)
a_check_that_stopped_at_the_syntax_does_not_count_as_how_long_a_check_takes :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_with_compiler(t, "sleep 1; echo $$ >> finished")
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, "package game\n")
	broken := testkit.compiler_error(client, "main.odin", "package game\n\nx := <error|)|>\n", "Syntax Error: Expected an operand")
	testkit.replace_fake_compiler(client, broken)
	testkit.change_document(client, "main.odin", "package game\n\nx := )\n")
	testkit.wait_for_compiler_runs(client, 2)
	time.sleep(testkit.QUIET_TIME)

	testkit.replace_fake_compiler(client, "sleep 1; echo $$ >> finished")
	testkit.change_document(client, "main.odin", "package game\n\nx := 1\n")
	testkit.wait_for_compiler_runs(client, 3)
	nearly_done := process_of(testkit.compiler_runs(client)[2])
	time.sleep(700 * time.Millisecond)
	testkit.change_document(client, "main.odin", "package game\n\nx := 2\n")
	testkit.wait_for_compiler_runs(client, 4)

	finished := testkit.read_file(client.directory, "odin/finished")
	testing.expectf(t, strings.contains(finished, fmt.tprintf("%d", nearly_done)), "compiler %d was stopped: %s", nearly_done, finished)
}

@(test)
an_edit_spared_by_the_running_compiler_is_checked_before_anything_older :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_with_compiler(t, "sleep 1", `
=== a/a.odin
package a
import "../lib"
=== b/b.odin
package b
import "../lib"
x := )
=== lib/lib.odin
package lib
`)
	defer testkit.disconnect(client)
	testkit.open_document(client, "b/b.odin", "package b\nimport \"../lib\"\nx := )\n")
	testkit.open_document(client, "lib/lib.odin", "package lib\n")
	time.sleep(4 * time.Second)
	before := len(testkit.compiler_runs(client))

	testkit.change_document(client, "lib/lib.odin", "package lib\ny := 1\n")
	testkit.wait_for_compiler_runs(client, before + 1)
	time.sleep(700 * time.Millisecond)
	testkit.change_document(client, "b/b.odin", "package b\nimport \"../lib\"\nx := )\nz := 1\n")
	time.sleep(4 * time.Second)

	checked := 0
	for run in testkit.compiler_runs(client)[before:] {
		if strings.contains(run, "/b ") {
			checked += 1
		}
	}
	testing.expectf(t, checked == 1, "b was checked %d times: %v", checked, testkit.compiler_runs(client)[before:])
}

