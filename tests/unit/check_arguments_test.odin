package unit_tests

import "../../src/check"
import "core:slice"
import "core:testing"

@(private = "file")
expect_arguments :: proc(t: ^testing.T, given: []string, expected: check.Arguments, loc := #caller_location) {
	arguments, problem := check.read_arguments(given, context.temp_allocator)
	testing.expect_value(t, problem, "", loc = loc)
	testing.expectf(t, slice.equal(arguments.paths, expected.paths), "%v is not %v", arguments.paths, expected.paths, loc = loc)
	testing.expect_value(t, arguments.writes_json, expected.writes_json, loc = loc)
	testing.expect_value(t, arguments.wants_help, expected.wants_help, loc = loc)
}

@(test)
the_arguments_of_a_check_are_paths_and_options_in_any_order :: proc(t: ^testing.T) {
	expect_arguments(t, {}, {})
	expect_arguments(t, {"game"}, {paths = {"game"}})
	expect_arguments(t, {"game", "--json", "menu/menu.odin"}, {paths = {"game", "menu/menu.odin"}, writes_json = true})
	expect_arguments(t, {"--help"}, {wants_help = true})
	expect_arguments(t, {"-h"}, {wants_help = true})
}

@(test)
an_unknown_option_of_a_check_is_a_problem :: proc(t: ^testing.T) {
	_, problem := check.read_arguments({"--jsn", "game"}, context.temp_allocator)
	testing.expect_value(t, problem, "unknown option --jsn")
	_, problem = check.read_arguments({""}, context.temp_allocator)
	testing.expect_value(t, problem, "a path is empty")
}
