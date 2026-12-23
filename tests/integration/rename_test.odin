package integration_tests

import "../semantics"
import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
Recorded_Renames :: struct {
	package_name: string,
	stride:       int,
	refused:      int,
	refused_back: int,
}

@(private = "file", rodata)
RECORDED := []Recorded_Renames {
	{"core:encoding/csv", 10, 1, 1},
	{"core:encoding/json", 80, 1, 2},
	{"core:text/regex", 60, 1, 1},
}

@(test)
renamed_packages_compile_and_can_be_renamed_back :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for recorded in RECORDED {
		folder, _ := strings.replace(recorded.package_name, ":", "/", 1)
		directory := testkit.path_in(ODIN_ROOT, folder)
		if !testing.expectf(t, os.is_directory(directory), "%s does not exist", directory) {
			continue
		}
		report := semantics.rename_and_back(t, {directory}, recorded.stride, semantics.check_with_compiler)
		for problem in report.problems {
			testing.expectf(t, false, "%s: %s", recorded.package_name, problem)
		}
		testing.expectf(t, report.renamed > 0 && report.names == report.renamed + total_of(report.refused), "%s: %d names, %d renamed", recorded.package_name, report.names, report.renamed)
		testing.expectf(t, total_of(report.refused) <= recorded.refused, "%s: %d renames refused, %d are recorded: %v", recorded.package_name, total_of(report.refused), recorded.refused, report.refused)
		testing.expectf(t, total_of(report.refused_back) <= recorded.refused_back, "%s: %d names could not be renamed back, %d are recorded: %v", recorded.package_name, total_of(report.refused_back), recorded.refused_back, report.refused_back)
	}
}

@(private = "file")
total_of :: proc(refused: map[string]int) -> (total: int) {
	for _, count in refused {
		total += count
	}
	return
}
