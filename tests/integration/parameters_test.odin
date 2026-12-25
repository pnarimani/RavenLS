package integration_tests

import "../semantics"
import "../testkit"
import "core:os"
import "core:testing"

@(private = "file")
Recorded_Refactorings :: struct {
	folder:    string,
	stride:    int,
	extracted: int,
	returned:  int,
}

@(private = "file", rodata)
RECORDED := []Recorded_Refactorings {
	{"core/text/scanner", 9, 10, 8},
	{"core/encoding/csv", 9, 10, 8},
}

@(test)
parameters_of_real_packages_are_extracted_and_deleted_and_still_compile :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for recorded in RECORDED {
		directory := testkit.path_in(ODIN_ROOT, recorded.folder)
		if !testing.expectf(t, os.is_directory(directory), "%s does not exist", directory) {
			continue
		}
		report := semantics.refactor_parameters(t, {directory}, recorded.stride, recorded.stride)
		for problem in report.problems {
			testing.expectf(t, false, "%s: %s", recorded.folder, problem)
		}
		testing.expectf(t, report.extracted >= recorded.extracted, "%s: only %d of %d expressions extracted: %v", recorded.folder, report.extracted, report.expressions, report.refused)
		testing.expectf(t, report.returned >= recorded.returned, "%s: only %d of %d extractions could be taken back: %v", recorded.folder, report.returned, report.tried_back, report.differences)
	}
}
