package integration_tests

import "../semantics"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
Recorded_Usages :: struct {
	package_name: string,
	stride:       int,
	unverified:   int,
	aliased:      int,
	generic:      int,
}

@(private = "file", rodata)
RECORDED := []Recorded_Usages {
	{"core:strings", 1, 0, 0, 0},
	{"core:fmt", 1, 106, 0, 0},
	{"core:mem/virtual", 1, 267 when ODIN_OS == .Linux else 265 when ODIN_OS == .Darwin else 256, 0, 0},
	{"core:encoding/json", 1, 12, 0, 0},
	{"core:hash/xxhash", 1, 98, 30, 0},
	{"core:crypto/sha2", 1, 139 when ODIN_OS == .Linux || ODIN_OS == .Windows else 121, 0, 50},
	{"core:math/linalg", 20, 54, 0, 0},
	{"core:os", 100, 20 when ODIN_OS == .Linux || ODIN_OS == .Windows else 30, 0, 0},
	{"vendor:box3d", 1, 17 when ODIN_OS == .Linux else 15, 32, 0},
	{"vendor:OpenEXRCore", 1, 2 when ODIN_OS == .Linux else 1, 20, 0},
}

@(test)
usages_are_those_the_compiler_knows :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for recorded in RECORDED {
		folder, _ := strings.replace(recorded.package_name, ":", "/", 1)
		directory := testkit.path_in(ODIN_ROOT, folder)
		client := semantics.start_for_usages(t, directory)
		report := semantics.compare_usages_in(client, directory, recorded.stride)
		testkit.disconnect(client)
		if !testing.expectf(t, report.problem == "" && report.declarations > 0 && report.agreed > 0, "%s could not be compared: %s", recorded.package_name, report.problem) {
			continue
		}
		for missing in report.missing {
			testing.expectf(t, false, "%s: %s", recorded.package_name, missing)
		}
		for wrong in report.wrong {
			testing.expectf(t, false, "%s: %s", recorded.package_name, wrong)
		}
		testing.expectf(t, report.unverified <= recorded.unverified, "%s: %d usages in code the compiler does not check, %d are recorded", recorded.package_name, report.unverified, recorded.unverified)
		testing.expectf(t, report.aliased <= recorded.aliased, "%s: %d usages of an alias, which the compiler reports for the name behind it, %d are recorded", recorded.package_name, report.aliased, recorded.aliased)
		testing.expectf(t, report.generic <= recorded.generic, "%s: %d usages in generic code that depend on the instance, %d are recorded", recorded.package_name, report.generic, recorded.generic)
	}
}

@(test)
a_failed_comparison_of_usages_can_be_read_after_its_server_ended :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	client := semantics.start_for_usages(t, directory)
	report := semantics.compare_usages_in(client, directory)
	testkit.disconnect(client)
	testing.expectf(t, strings.has_prefix(report.problem, "the compiler exported nothing"), "%q", report.problem)
}
