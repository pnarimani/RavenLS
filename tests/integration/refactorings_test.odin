package integration_tests

import "../semantics"
import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
Recorded_Refactorings :: struct {
	package_name: string,
	stride:       int,
	extracted:    int,
	restored:     int,
	inlined:      int,
}

@(private = "file", rodata)
RECORDED := []Recorded_Refactorings {
	{"core:encoding/csv", 10, 30, 27, 0},
	{"core:container/queue", 10, 20, 20, 0},
	{"tests:fixtures/programs/refactored", 1, 150, 140, 14},
}

@(test)
refactored_code_compiles_behaves_and_keeps_every_meaning :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for recorded in RECORDED {
		collection, _, path := strings.partition(recorded.package_name, ":")
		directory := testkit.path_in(ODIN_ROOT, strings.concatenate({collection, "/", path}))
		if collection == "tests" {
			directory = testkit.path_in(#directory, strings.concatenate({"../", path}))
		}
		if !testing.expectf(t, os.is_directory(directory), "%s does not exist", directory) {
			continue
		}
		report := semantics.refactor_and_check(t, {directory}, recorded.stride)
		for problem in report.problems {
			testing.expectf(t, false, "%s: %s", recorded.package_name, problem)
		}
		testing.expectf(t, report.extracted >= recorded.extracted && report.restored >= recorded.restored, "%s: %d extracted, %d given back by inline: %v %v", recorded.package_name, report.extracted, report.restored, report.refused, report.differences)
		testing.expectf(t, report.inlined >= recorded.inlined, "%s: %d of %d inlined: %v", recorded.package_name, report.inlined, report.values, report.refused)
		testing.expectf(t, collection != "tests" || report.runs == 2, "%s: the program ran %d times", recorded.package_name, report.runs)
	}
}
