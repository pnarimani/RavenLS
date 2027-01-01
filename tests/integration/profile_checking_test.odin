#+build darwin, linux
package integration_tests

import "../../src/services/checking"
import "../../src/workspace"
import "../testkit"
import "core:fmt"
import "core:os"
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
=== ravenls.json5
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
=== ravenls.json5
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

@(private = "file")
TWO_PACKAGES :: `
=== a/a.odin
package a
=== b/b.odin
package b
=== ravenls.json5
{"odin_root": "odin", "profiles": {"editor": {"defines": {"EDITOR": true}}}}
`

@(private = "file")
editor_runs_of :: proc(client: ^testkit.Client, directory: string) -> (count: int) {
	for run in testkit.compiler_runs(client) {
		if strings.contains(run, "-define:EDITOR=true") && strings.contains(run, fmt.tprintf("/%s ", directory)) {
			count += 1
		}
	}
	return
}

@(private = "file")
wait_for_editor_runs :: proc(client: ^testkit.Client, directory: string, count: int, loc := #caller_location) {
	started := time.tick_now()
	for editor_runs_of(client, directory) < count {
		if time.tick_since(started) > testkit.ANSWER_TIMEOUT {
			testing.expectf(client.t, false, "the other profile checked %s %d times, not %d", directory, editor_runs_of(client, directory), count, loc = loc)
			return
		}
		time.sleep(time.Millisecond)
	}
}

@(test)
another_profile_checks_again_only_the_packages_that_changed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_profiled(t, TWO_PACKAGES)
	defer testkit.disconnect(client)
	testkit.open_document(client, "b/b.odin", "package b\n")
	wait_for_editor_runs(client, "a", 1)
	wait_for_editor_runs(client, "b", 1)
	testkit.expect_no_diagnostics(client, "=== b/b.odin\npackage b\n")
	time.sleep(testkit.QUIET_TIME)
	before := editor_runs_of(client, "b")

	testkit.change_document(client, "a/a.odin", "package a\n\nx := 1\n")
	wait_for_editor_runs(client, "a", editor_runs_of(client, "a") + 1)
	time.sleep(testkit.QUIET_TIME)

	testing.expect_value(t, editor_runs_of(client, "b"), before)
}

@(test)
another_profile_shows_each_package_once_it_is_checked :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_profiled(t, TWO_PACKAGES)
	defer testkit.disconnect(client)
	wait_for_editor_runs(client, "a", 1)
	editor := testkit.compiler_error(client, "a/a.odin", "package a\n\n<error|x|> := 1\n", "Broken")
	testkit.replace_fake_compiler(client, fmt.tprintf("case \"$*\" in\n*-define:EDITOR=true*)\ncase \"$*\" in\n*/b\\ *)\nsleep 1000\n;;\n*)\n%s\n;;\nesac\n;;\nesac", editor))
	testkit.open_document(client, "b/b.odin", "package b\n")

	testkit.change_document(client, "a/a.odin", "package a\n\nx := 1\n")

	expect_diagnostics(client, "=== a/a.odin\npackage a\n\n<error: [editor] Broken|x|> := 1\n")
}

@(private = "file")
wait_for_runs_with :: proc(client: ^testkit.Client, part: string, count: int, loc := #caller_location) {
	started := time.tick_now()
	for {
		found := 0
		for run in testkit.compiler_runs(client) {
			if strings.contains(run, part) {
				found += 1
			}
		}
		if found >= count {
			return
		}
		if time.tick_since(started) > testkit.ANSWER_TIMEOUT {
			testing.expectf(client.t, false, "%d runs with %s, not %d", found, part, count, loc = loc)
			return
		}
		time.sleep(time.Millisecond)
	}
}

@(test)
a_file_only_another_target_builds_is_checked_again_when_it_changes :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_profiled(t, `
=== main.odin
#+build windows
package game
=== ravenls.json5
{"odin_root": "odin", "target": "darwin_arm64", "profiles": {"windows": {"target": "windows_amd64"}}}
`)
	defer testkit.disconnect(client)
	wait_for_runs_with(client, "windows_amd64", 1)
	time.sleep(testkit.QUIET_TIME)

	testkit.change_document(client, "main.odin", "#+build windows\npackage game\n\nx := 1\n")

	wait_for_runs_with(client, "windows_amd64", 2)
}

@(test)
another_profile_checks_again_when_a_library_changes_on_disk :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	library := testkit.create_directory(nil)
	defer testkit.remove_directory(library)
	testkit.write_file(library, "lib/lib.odin", "package lib\n")
	client := open_profiled(t, fmt.tprintf("\n=== main.odin\npackage game\n\nimport \"mine:lib\"\n=== ravenls.json5\n{{\"odin_root\": \"odin\", \"collections\": {{\"mine\": %q}}, \"profiles\": {{\"editor\": {{\"defines\": {{\"EDITOR\": true}}}}}}}}\n", workspace.canonical_path(library)))
	defer testkit.disconnect(client)
	wait_for_editor_runs_of_any(client, 1)
	time.sleep(testkit.QUIET_TIME)

	testkit.write_file(library, "lib/lib.odin", "package lib\n\nx := 1\n")
	relative, _ := os.get_relative_path(client.directory, workspace.canonical_path(library), context.temp_allocator)
	testkit.tell_changed_on_disk(client, fmt.tprintf("%s/lib/lib.odin", relative))

	wait_for_editor_runs_of_any(client, 2)
}

@(private = "file")
wait_for_editor_runs_of_any :: proc(client: ^testkit.Client, count: int, loc := #caller_location) {
	wait_for_runs_with(client, "-define:EDITOR=true", count, loc = loc)
}

@(test)
results_of_other_packages_move_with_the_edited_text :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := open_profiled(t, `
=== a/a.odin
package a
import "../lib"
=== b/b.odin
package b
import "../lib"
=== lib/lib.odin
package lib

y := 1
=== ravenls.json5
{"odin_root": "odin", "profiles": {"editor": {"defines": {"EDITOR": true}}}}
`)
	defer testkit.disconnect(client)
	testkit.open_document(client, "b/b.odin", "package b\nimport \"../lib\"\n")
	testkit.open_document(client, "lib/lib.odin", "package lib\n\ny := 1\n")
	before := testkit.compiler_error(client, "lib/lib.odin", "package lib\n\n<error|y|> := 1\n", "Broken")
	testkit.replace_fake_compiler(client, fmt.tprintf("case \"$*\" in\n*-define:EDITOR=true*)\n%s\n;;\nesac", before))
	testkit.change_document(client, "a/a.odin", "package a\nimport \"../lib\"\n\n")
	testkit.change_document(client, "b/b.odin", "package b\nimport \"../lib\"\n\n")
	testkit.change_document(client, "lib/lib.odin", "package lib\n\ny := 1\n\n")
	expect_diagnostics(client, "=== lib/lib.odin\npackage lib\n\n<error: [editor] Broken|y|> := 1\n\n")
	wait_for_editor_runs(client, "lib", 1)
	time.sleep(testkit.QUIET_TIME)

	after := testkit.compiler_error(client, "lib/lib.odin", "package lib\n\n\n\n<error|y|> := 1\n", "Broken")
	testkit.replace_fake_compiler(client, fmt.tprintf("case \"$*\" in\n*-define:EDITOR=true*)\ncase \"$*\" in\n*/b\\ *)\nsleep 1000\n;;\n*)\n%s\n;;\nesac\n;;\nesac", after))
	testkit.change_document(client, "lib/lib.odin", "package lib\n\n\n\ny := 1\n")

	expect_diagnostics(client, "=== lib/lib.odin\npackage lib\n\n\n\n<error: [editor] Broken|y|> := 1\n")
}

