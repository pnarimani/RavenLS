package integration_tests

import "../semantics"
import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"

PROGRAMS_WITH_IF :: #config(PROGRAMS_WITH_IF, 2)

@(test)
inverted_programs_print_the_same :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for seed in 1 ..= u64(PROGRAMS_WITH_IF) {
		original := semantics.random_program(seed, 12)
		expected := printed_by(t, original)
		changed := 0
		for wants_swap in ([]bool{false, true}) {
			code := original
			for round in 0 ..< 2 {
				inverted := semantics.invert_each(t, code, wants_swap && round == 0)
				changed += inverted.changed
				code = inverted.code
				actual := printed_by(t, code)
				testing.expectf(t, actual == expected, "seed %d, swap %v, round %d prints something else:\n%s\n--- before\n%s", seed, wants_swap, round, code, original)
			}
		}
		testing.expectf(t, changed > 100, "seed %d: only %d places were inverted", seed, changed)
	}
}

Recorded_Inversions :: struct {
	package_name: string,
	stride:       int,
	refused:      int,
}

@(private = "file", rodata)
RECORDED := []Recorded_Inversions {
	{"core:encoding/csv", 1, 2},
	{"core:text/regex", 1, 0},
	{"vendor:microui", 2, 0},
}

@(test)
inverted_packages_compile_and_can_be_inverted_back :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for recorded in RECORDED {
		folder, _ := strings.replace(recorded.package_name, ":", "/", 1)
		report := semantics.invert_and_back(t, testkit.path_in(ODIN_ROOT, folder), recorded.stride)
		for problem in report.problems {
			testing.expectf(t, false, "%s: %s", recorded.package_name, problem)
		}
		changed, refused := 0, 0
		for _, count in report.changed {
			changed += count
		}
		for _, count in report.refused {
			refused += count
		}
		testing.expectf(t, changed > 20 && report.reverted > 20, "%s: %d places, %d changed, %d inverted back", recorded.package_name, report.places, changed, report.reverted)
		testing.expectf(t, refused <= recorded.refused, "%s: %d refused, %d are recorded: %v", recorded.package_name, refused, recorded.refused, report.refused)
	}
}

@(private = "file")
printed_by :: proc(t: ^testing.T, code: string) -> string {
	directory := testkit.create_directory({{"main.odin", {text = code}}})
	defer testkit.remove_directory(directory)
	program := testkit.path_in(directory, "program.bin")
	state, output, errors, _ := os.process_exec({command = {"odin", "run", directory, strings.concatenate({"-out:", program})}}, context.allocator)
	testing.expectf(t, state.success, "the program does not run:\n%s\n%s", code, string(errors))
	return string(output)
}
