package unit_tests

import "../../src/compiler"
import "../../src/workspace"
import "core:strings"
import "core:testing"

@(private = "file")
EVERYTHING :: compiler.Abilities{.Json_Errors, .Overlay, .Several_Packages, .Quiet_Defines}

@(private = "file")
expect_command :: proc(t: ^testing.T, settings: workspace.Settings, check: compiler.Check, expected: string, abilities := EVERYTHING, loc := #caller_location) {
	settings := settings
	if settings.target.name == "" {
		settings.target = workspace.host_target()
	}
	command := compiler.command_for("/odin/odin", &settings, abilities, check, context.temp_allocator)
	testing.expect_value(t, strings.join(command, " ", context.temp_allocator), expected, loc = loc)
}

@(test)
one_package_is_checked_as_a_library :: proc(t: ^testing.T) {
	expect_command(t, {}, {packages = {"/game"}}, "/odin/odin check /game -json-errors -no-entry-point -max-error-count:1000 -ignore-unused-defineables")
}

@(test)
several_packages_are_checked_together :: proc(t: ^testing.T) {
	expect_command(t, {}, {packages = {"/game", "/my tools"}, overlay = "/tmp/overlay.json"}, "/odin/odin check /game /my tools -workspace -json-errors -no-entry-point -max-error-count:1000 -ignore-unused-defineables -overlay:/tmp/overlay.json")
}

@(test)
a_single_file_is_checked_on_its_own :: proc(t: ^testing.T) {
	expect_command(t, {}, {single_file = "/scripts/build.odin"}, "/odin/odin check /scripts/build.odin -file -json-errors -no-entry-point -max-error-count:1000 -ignore-unused-defineables")
}

@(test)
the_configuration_reaches_the_compiler :: proc(t: ^testing.T) {
	when ODIN_OS == .Windows {
		target_name :: "linux_amd64"
	} else {
		target_name :: "windows_amd64"
	}
	target, _ := workspace.parse_target(target_name)
	engine := workspace.canonical_path(#directory, context.temp_allocator)
	settings := workspace.Settings {
		target = target,
		collections = {{"base", "/odin/base"}, {"core", "/odin/core"}, {"engine", engine}, {"gone", strings.concatenate({engine, "/gone"}, context.temp_allocator)}, {"vendor", "/odin/vendor"}},
		defines = {{"DEBUG_MENU", "true"}, {"TITLE", "My Game"}},
		check_flags = {"-vet", "-strict-style"},
	}
	expected := strings.concatenate({"/odin/odin check /game -json-errors -no-entry-point -max-error-count:1000 -target:", target_name, " -collection:engine=", engine, " -define:DEBUG_MENU=true -define:TITLE=My Game -vet -strict-style"}, context.temp_allocator)
	expect_command(t, settings, {packages = {"/game"}}, expected, {.Json_Errors})
}

@(test)
custom_attributes_reach_the_compiler_once :: proc(t: ^testing.T) {
	settings := workspace.Settings {
		custom_attributes = {"serialized", "hot"},
		check_flags = {"-custom-attribute:hot", "-custom-attribute:cold"},
	}
	expect_command(t, settings, {packages = {"/game"}}, "/odin/odin check /game -json-errors -no-entry-point -max-error-count:1000 -custom-attribute:serialized -custom-attribute:hot -custom-attribute:cold", {.Json_Errors})
}

@(test)
flags_that_would_break_the_report_are_left_out :: proc(t: ^testing.T) {
	settings := workspace.Settings {
		check_flags = {"-help", "-json-errors", "-overlay:mine.json", "-no-entry-point", "-file", "-workspace", "-target:linux_amd64", "-error-pos-style:unix", "-show-timings", "-export-timings:json", "-collection:core=/mine", "-vet", "-vet", "-max-error-count:5"},
	}
	expect_command(t, settings, {packages = {"/game"}}, "/odin/odin check /game -json-errors -no-entry-point -vet -max-error-count:5", {.Json_Errors})
	ignored := strings.join(compiler.ignored_flags(&settings, context.temp_allocator), " ", context.temp_allocator)
	testing.expect_value(t, ignored, "-help -json-errors -overlay:mine.json -no-entry-point -file -workspace -target:linux_amd64 -error-pos-style:unix -show-timings -export-timings:json -collection:core=/mine")
}

@(test)
abilities_are_read_from_the_help :: proc(t: ^testing.T) {
	testing.expect_value(t, compiler.abilities_in("\t-json-errors\n\t-overlay:<filename>\n\t-workspace\n\t-ignore-unused-defineables\n"), EVERYTHING)
	testing.expect_value(t, compiler.abilities_in("\t-json-errors\n\t\tprints, unlike -overlay or -workspaces\n\t-vet\n"), compiler.Abilities{.Json_Errors})
	testing.expect_value(t, compiler.abilities_in(""), compiler.Abilities{})
}
