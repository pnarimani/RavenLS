package integration_tests

import "../testkit"
import "core:strings"
import "core:testing"
import "core:fmt"
import "core:time"
import "../../src/machine"

@(private = "file")
LIBRARY :: `
=== lib/lib.odin
package lib

Thing :: struct {}

everywhere_thing :: proc(t: Thing) {}
=== lib/lib_windows.odin
package lib

only_windows_thing :: proc(t: Thing) {}

both_systems_thing :: proc(t: Thing) {}
=== lib/lib_darwin.odin
package lib

only_darwin_thing :: proc(t: Thing) {}

both_systems_thing :: proc(t: Thing) {}
`

@(private = "file")
FLAGGED :: `
=== lib/lib.odin
package lib

Thing :: struct {}

when ODIN_DEBUG {
	only_debug_thing :: proc(t: Thing) {}
	either_way_thing :: proc(t: Thing) {}
} else {
	only_release_thing :: proc(t: Thing) {}
	either_way_thing :: proc(t: Thing) {}
}
=== lib/flags.odin
package lib

TRACING :: #config(TRACING, false)
ON_APPLE :: ODIN_OS == .Darwin
=== lib/traced.odin
package lib

when TRACING {
	only_traced_thing :: proc(t: Thing) {}
}

when ON_APPLE {
	only_apple_thing :: proc(t: Thing) {}
}
`

@(private = "file")
MAC :: `"target": "darwin_arm64"`

@(private = "file")
MAC_AND_WINDOWS :: `"target": "darwin_arm64", "profiles": {"windows": {"target": "windows_amd64"}}`

@(private = "file")
MAC_IN_DEBUG :: `"target": "darwin_arm64", "check_flags": ["-debug"]`

@(private = "file")
expect_after_indexing :: proc(t: ^testing.T, settings, source: string, includes: []string, excludes: []string, loc := #caller_location) {
	client := testkit.start_indexed_server(t, source, settings, loc = loc)
	defer testkit.stop_server(client, loc)
	testkit.complete_once(client, source, loc)
	testkit.wait_for_index(client, loc)
	expect_completions(client, source, includes, excludes, loc = loc)
}

@(private = "file")
auto_imports :: proc(names: ..string) -> []string {
	labels := make([]string, len(names), context.temp_allocator)
	for name, i in names {
		labels[i] = strings.concatenate({"lib.", name}, context.temp_allocator)
	}
	return labels
}

@(test)
a_windows_file_offers_what_only_windows_has :: proc(t: ^testing.T) {
	expect_after_indexing(t, MAC, `
=== app/main_windows.odin
package app

run :: proc() {
	thing<|>
}
` + LIBRARY, auto_imports("everywhere_thing", "only_windows_thing", "both_systems_thing"), auto_imports("only_darwin_thing"))
	expect_after_indexing(t, MAC, `
=== app/main_windows.odin
package app

import "../lib"

run :: proc(t: lib.Thing) {
	t.<|>
}
` + LIBRARY, {"everywhere_thing", "only_windows_thing", "both_systems_thing"}, {"only_darwin_thing"})
}

@(test)
a_shared_file_of_one_build_offers_what_that_build_has :: proc(t: ^testing.T) {
	expect_after_indexing(t, MAC, `
=== app/main.odin
package app

run :: proc() {
	thing<|>
}
` + LIBRARY, auto_imports("everywhere_thing", "only_darwin_thing"), auto_imports("only_windows_thing"))
}

@(test)
a_shared_file_of_two_systems_offers_only_what_both_have :: proc(t: ^testing.T) {
	expect_after_indexing(t, MAC_AND_WINDOWS, `
=== app/main.odin
package app

run :: proc() {
	thing<|>
}
` + LIBRARY, auto_imports("everywhere_thing", "both_systems_thing"), auto_imports("only_darwin_thing", "only_windows_thing"))
	expect_after_indexing(t, MAC_AND_WINDOWS, `
=== app/main.odin
package app

import "../lib"

run :: proc(t: lib.Thing) {
	t.<|>
}
` + LIBRARY, {"everywhere_thing", "both_systems_thing"}, {"only_darwin_thing", "only_windows_thing"})
	expect_after_indexing(t, MAC_AND_WINDOWS, `
=== app/main.odin
package app

import "../lib"

run :: proc() {
	lib.<|>
}
` + LIBRARY, {"everywhere_thing", "both_systems_thing"}, {"only_darwin_thing", "only_windows_thing"})
}

@(test)
a_branch_for_a_system_offers_what_that_system_has :: proc(t: ^testing.T) {
	expect_after_indexing(t, MAC, `
=== app/main.odin
package app

run :: proc() {
	when ODIN_OS == .Windows {
		thing<|>
	}
}
` + LIBRARY, auto_imports("everywhere_thing", "only_windows_thing"), auto_imports("only_darwin_thing"))
}

@(test)
what_only_a_debug_build_has_stays_out_of_plain_code :: proc(t: ^testing.T) {
	for settings in ([]string{MAC, MAC_IN_DEBUG}) {
		expect_after_indexing(t, settings, testkit.join_source(`
=== app/main.odin
package app

run :: proc() {
	thing<|>
}
`, FLAGGED), auto_imports("either_way_thing", "only_apple_thing"), auto_imports("only_debug_thing", "only_release_thing", "only_traced_thing"))
		expect_after_indexing(t, settings, testkit.join_source(`
=== app/main.odin
package app

import "../lib"

run :: proc(t: lib.Thing) {
	t.<|>
}
`, FLAGGED), {"either_way_thing", "only_apple_thing"}, {"only_debug_thing", "only_release_thing", "only_traced_thing"})
		expect_after_indexing(t, settings, testkit.join_source(`
=== app/main.odin
package app

import "../lib"

run :: proc() {
	lib.<|>
}
`, FLAGGED), {"either_way_thing", "only_apple_thing"}, {"only_debug_thing", "only_release_thing", "only_traced_thing"})
	}
}

@(test)
a_debug_branch_offers_what_only_a_debug_build_has :: proc(t: ^testing.T) {
	for settings in ([]string{MAC, MAC_IN_DEBUG}) {
		expect_after_indexing(t, settings, testkit.join_source(`
=== app/main.odin
package app

run :: proc() {
	when ODIN_DEBUG {
		thing<|>
	}
}
`, FLAGGED), auto_imports("either_way_thing", "only_debug_thing"), auto_imports("only_release_thing", "only_traced_thing"))
		expect_after_indexing(t, settings, testkit.join_source(`
=== app/main.odin
package app

import "../lib"

run :: proc(t: lib.Thing) {
	when ODIN_DEBUG {
		t.<|>
	}
}
`, FLAGGED), {"either_way_thing", "only_debug_thing"}, {"only_release_thing", "only_traced_thing"})
		expect_after_indexing(t, settings, testkit.join_source(`
=== app/main.odin
package app

import "../lib"

run :: proc() {
	when ODIN_DEBUG {
		lib.<|>
	}
}
`, FLAGGED), {"either_way_thing", "only_debug_thing"}, {"only_release_thing", "only_traced_thing"})
	}
}

@(test)
the_other_branch_offers_what_only_a_release_build_has :: proc(t: ^testing.T) {
	expect_after_indexing(t, MAC_IN_DEBUG, `
=== app/main.odin
package app

run :: proc() {
	when ODIN_DEBUG {
	} else {
		thing<|>
	}
}
` + FLAGGED, auto_imports("either_way_thing", "only_release_thing"), auto_imports("only_debug_thing"))
}

@(test)
a_branch_for_a_constant_offers_what_stands_behind_it :: proc(t: ^testing.T) {
	expect_after_indexing(t, MAC, `
=== app/main.odin
package app

import "../lib"

run :: proc(t: lib.Thing) {
	when lib.TRACING {
		t.<|>
	}
}
` + FLAGGED, {"only_traced_thing", "either_way_thing"}, {"only_debug_thing"})
}

@(test)
names_of_the_own_package_follow_the_same_rule :: proc(t: ^testing.T) {
	source := `
=== main.odin
package app

run :: proc() {
	thing<|>
}
=== debug.odin
package app

when ODIN_DEBUG {
	own_debug_thing :: proc() {}
}

own_plain_thing :: proc() {}
`
	expect_after_indexing(t, MAC_IN_DEBUG, source, {"own_plain_thing"}, {"own_debug_thing"})
	inside, _ := strings.replace(source, "thing<|>", "when ODIN_DEBUG {\n\t\tthing<|>\n\t}", 1, context.temp_allocator)
	for settings in ([]string{MAC, MAC_IN_DEBUG}) {
		expect_after_indexing(t, settings, inside, {"own_plain_thing", "own_debug_thing"}, {})
	}
}

@(test)
a_branch_in_a_shared_file_still_holds_for_every_build_that_compiles_it :: proc(t: ^testing.T) {
	source := `
=== app/main.odin
package app

run :: proc() {
	when ODIN_DEBUG {
		thing<|>
	}
}
` + LIBRARY
	expect_after_indexing(t, MAC_AND_WINDOWS, source, auto_imports("everywhere_thing", "both_systems_thing"), auto_imports("only_darwin_thing", "only_windows_thing"))
	expect_after_indexing(t, `"target": "darwin_arm64", "defines": {"EDITOR": true}, "profiles": {"windows": {"target": "windows_amd64"}}`, testkit.join_source(`
=== app/main.odin
package app

run :: proc() {
	when #config(EDITOR, false) {
		thing<|>
	}
}
`, LIBRARY), auto_imports("everywhere_thing"), auto_imports("only_darwin_thing", "only_windows_thing"))
	expect_after_indexing(t, `"target": "darwin_arm64", "profiles": {"windows": {"target": "windows_amd64"}, "editor": {"defines": {"EDITOR": true}}}, "default_profile": "editor"`, testkit.join_source(`
=== app/main.odin
package app

run :: proc() {
	when #config(EDITOR, false) {
		thing<|>
	}
}
`, LIBRARY), auto_imports("everywhere_thing", "only_darwin_thing"), auto_imports("only_windows_thing"))
}

@(test)
what_is_typed_in_a_file_of_another_system_reaches_that_system :: proc(t: ^testing.T) {
	main := `
=== app/main_windows.odin
package app

run :: proc() {
	thing<|>
}
`
	source := testkit.join_source(main, LIBRARY)
	client := start_indexed_server(t, source, MAC)
	defer testkit.disconnect(client)
	expect_eventually(t, client, source, "lib.only_windows_thing")
	testkit.open_document(client, "lib/lib_windows.odin", "package lib\n\nonly_windows_thing :: proc() {}\n")
	testkit.change_document(client, "lib/lib_windows.odin", "package lib\n\nonly_windows_thing :: proc() {}\ntyped_windows_thing :: proc() {}\n")
	expect_eventually(t, client, testkit.join_source(main, "\n=== app/other.odin\npackage app\n"), "lib.typed_windows_thing")
}

@(test)
files_of_many_systems_can_be_used_in_turn :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start_indexed_server(t, "\n=== app/plain.odin\npackage app\n" + LIBRARY, MAC)
	defer testkit.disconnect(client)
	for system in ([]string{"windows", "linux", "freebsd", "windows"}) {
		source := fmt.tprintf("\n=== app/main_%s.odin\npackage app\n\nrun :: proc() {{\n\tthing<|>\n}}\n%s", system, LIBRARY)
		expect_eventually(t, client, source, "lib.everywhere_thing")
		expect_completions(client, source, excludes = auto_imports("only_darwin_thing"))
		if system == "windows" {
			expect_eventually(t, client, source, "lib.only_windows_thing")
		}
	}
}

@(test)
a_half_typed_condition_offers_nothing_that_needs_a_flag :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for condition in ([]string{"when {\n\t\tthing<|>\n\t}", "when ODIN_ {\n\t\tthing<|>\n\t}", "when ODIN_DEBUG && {\n\t\tthing<|>\n\t}", "when !ODIN_DEBUG {\n\t\tthing<|>"}) {
		source := fmt.tprintf("\n=== app/main.odin\npackage app\n\nrun :: proc() {{\n\t%s\n}}\n%s", condition, FLAGGED)
		expect_after_indexing(t, MAC, source, nil, auto_imports("only_debug_thing"))
	}
}

@(test)
other_systems_are_given_up_when_memory_is_critical :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := `
=== app/main_windows.odin
package app

run :: proc() {
	thing<|>
}
` + LIBRARY
	files, _ := testkit.parse_project(source)
	pressure := machine.Pressure.Critical
	options := testkit.with_index(testkit.default_options())
	options.odin_root = testkit.fixture_root()
	options.settings = MAC
	options.reader = {&pressure, proc(data: rawptr) -> machine.Reading {return {32 << 30, (^machine.Pressure)(data)^, .Battery}}, time.Millisecond}
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	time.sleep(50 * time.Millisecond)
	testkit.complete_once(client, source)
	testkit.wait_for_index(client)
	expect_completions(client, source, auto_imports("everywhere_thing"), auto_imports("only_darwin_thing"))
}

@(test)
a_debug_branch_keeps_private_names_private :: proc(t: ^testing.T) {
	source := `
=== app/main.odin
package app

import "../lib"

run :: proc() {
	when ODIN_DEBUG {
		lib.<|>
	}
}
=== app/other.odin
package app

when ODIN_DEBUG {
	@(private = "file")
	other_file_only :: proc() {}

	@(private)
	package_wide :: proc() {}
}
=== lib/lib.odin
package lib

when ODIN_DEBUG {
	@(private)
	package_only :: proc() {}

	@(private = "file")
	file_only :: proc() {}

	for_everyone :: proc() {}
}
`
	expect_after_indexing(t, MAC, source, {"for_everyone"}, {"package_only", "file_only"})
	own, _ := strings.replace(source, "lib.<|>", "<|>", 1, context.temp_allocator)
	expect_after_indexing(t, MAC, own, {"package_wide"}, {"other_file_only"})
}

@(private = "file")
expect_eventually :: proc(t: ^testing.T, client: ^testkit.Client, source, label: string, loc := #caller_location) {
	started := time.tick_now()
	for !testkit.is_completion_offered(client, source, label, loc) {
		if time.tick_since(started) > testkit.ANSWER_TIMEOUT {
			testing.expectf(t, false, "%s is never offered", label, loc = loc)
			return
		}
		time.sleep(5 * time.Millisecond)
	}
}

