#+build darwin, linux
package integration_tests

import "../../src/services/checking"
import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
PROJECT :: `
=== main.odin
package game

x := y

EDITOR :: #config(EDITOR, false)

when EDITOR {
	z := w
}
=== ravenls.json
{"odin_root": "odin", "profiles": {"editor": {"defines": {"EDITOR": true}}}}
`

@(private = "file")
CODE :: "package game\n\nx := y\n\nEDITOR :: #config(EDITOR, false)\n\nwhen EDITOR {\n\tz := w\n}\n"

@(private = "file")
open_profiled :: proc(t: ^testing.T, project := PROJECT) -> ^testkit.Client {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(project)
	options := testkit.default_options()
	options.services = {checking.SERVICE}
	client := testkit.connect_in_process(t, files, options)
	testkit.install_fake_compiler(client, "exit 0")
	testkit.initialize(client, options)
	testkit.open_document(client, files[0].path, files[0].source.text)
	testkit.wait_for_compiler_runs(client, 1)
	return client
}

@(private = "file")
answering :: proc(client: ^testkit.Client, active, editor: string, typed := CODE + "\n") {
	testkit.replace_fake_compiler(client, fmt.tprintf("case \"$*\" in\n*-define:EDITOR=true*)\n%s\n;;\n*)\n%s\n;;\nesac", editor, active))
	testkit.change_document(client, "main.odin", typed)
}

@(private = "file")
wait_for_editor_run :: proc(client: ^testkit.Client) {
	started := time.tick_now()
	for time.tick_since(started) < testkit.ANSWER_TIMEOUT {
		for run in testkit.compiler_runs(client) {
			if strings.contains(run, "-define:EDITOR=true") {
				return
			}
		}
		time.sleep(time.Millisecond)
	}
	testing.expect(client.t, false, "the other profile was not checked")
}

@(test)
errors_of_another_profile_follow_those_of_the_active_one :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_profiled(t)
	defer testkit.disconnect(client)
	active := testkit.compiler_error(client, "main.odin", "package game\n\nx := <error|y|>\n", "Undeclared name: y")
	editor := testkit.compiler_errors(
		client,
		"main.odin",
		"package game\n\nx := <error|y|>\n\nEDITOR :: #config(EDITOR, false)\n\nwhen EDITOR {\n\tz := <error|w|>\n}\n",
		"Undeclared name: y",
		"Undeclared name: w",
	)
	answering(client, active, editor)
	expect_diagnostics(client, "package game\n\nx := <error: Undeclared name: y|y|>\n\nEDITOR :: #config(EDITOR, false)\n\nwhen EDITOR {\n\tz := <error: [editor] Undeclared name: w|w|>\n}\n\n")
	answering(client, "exit 0", "exit 0")
	testkit.change_document(client, "main.odin", CODE)
	expect_no_diagnostics(client, CODE)
}

@(test)
a_profile_that_does_not_compile_the_open_file_is_not_run :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_profiled(t, `
=== main_darwin.odin
package game
=== ravenls.json
{"odin_root": "odin", "target": "darwin_arm64", "profiles": {"windows": {"target": "windows_amd64"}}}
`)
	defer testkit.disconnect(client)
	testkit.change_document(client, "main_darwin.odin", "package game\n\nx := 1\n")
	testkit.wait_for_compiler_runs(client, 2)
	expect_no_diagnostics(client, "=== main_darwin.odin\npackage game\n\nx := 1\n")
	for run in testkit.compiler_runs(client) {
		testing.expectf(t, !strings.contains(run, "windows_amd64"), "ran %s", run)
	}
}

@(test)
a_slow_profile_does_not_hold_up_the_active_one :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_profiled(t)
	defer testkit.disconnect(client)
	active := testkit.compiler_error(client, "main.odin", "package game\n\nx := <error|y|>\n", "Undeclared name: y")
	answering(client, active, "sleep 1000")
	expect_diagnostics(client, "package game\n\nx := <error: Undeclared name: y|y|>\n\nEDITOR :: #config(EDITOR, false)\n\nwhen EDITOR {\n\tz := w\n}\n\n")
	wait_for_editor_run(client)
	answering(client, "exit 0", "sleep 1000")
	testkit.change_document(client, "main.odin", CODE)
	expect_no_diagnostics(client, CODE)
}

@(private = "file")
refused_with :: proc(flag: string) -> string {
	return fmt.tprintf("echo 'Unknown flag: %s' >&2\nexit 1", flag)
}

@(private = "file")
expect_refusal :: proc(client: ^testkit.Client, flag: string, loc := #caller_location) {
	message, arrived := testkit.wait_for_call(client, .Notification, "window/showMessage")
	testing.expectf(client.t, arrived && strings.contains(message.params, flag), "nobody said that %s was refused: %s", flag, message.params, loc = loc)
}

@(test)
a_refused_profile_does_not_hide_that_the_active_build_is_refused_too :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_profiled(t)
	defer testkit.disconnect(client)
	answering(client, "exit 0", refused_with("-editor"))
	expect_refusal(client, "-editor")
	answering(client, refused_with("-active"), "exit 0", CODE + "\n\n")
	expect_refusal(client, "-active")
}
