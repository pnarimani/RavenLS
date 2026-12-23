package integration_tests

import "../../src/workspace"
import "../semantics"
import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
Agreement :: struct {
	package_name: string,
	differences:  int,
	accepted:     int,
}

@(private = "file")
TARGET :: "darwin_arm64"

@(private = "file", rodata)
RECORDED := []Agreement {
	{"base:sanitizer", 0, 0},
	{"core:strings", 0, 52},
	{"core:slice", 0, 110},
	{"core:mem", 0, 133},
	{"core:mem/virtual", 0, 38},
	{"core:fmt", 0, 364},
	{"core:reflect", 0, 989},
	{"core:encoding/json", 0, 462},
	{"core:container/small_array", 0, 42},
	{"core:container/xar", 0, 115},
	{"core:sync", 0, 30},
	{"core:net", 0, 208},
	{"core:os", 0, 71},
	{"core:math/linalg", 7, 1764},
	{"core:math/cmplx", 10, 1},
	{"core:simd", 1, 185},
	{"core:hash/xxhash", 1, 103},
	{"core:compress/deflate", 3, 949},
	{"core:crypto/sha2", 0, 215},
	{"core:odin/ast", 0, 1414},
	{"vendor:box3d", 0, 113},
	{"vendor:raylib", 0, 101},
	{"vendor:sdl3", 8, 215},
	{"vendor:OpenEXRCore", 0, 49},
}

@(test)
names_mean_what_they_mean_to_the_compiler :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	project := testkit.create_directory(nil)
	defer testkit.remove_directory(project)
	testkit.write_file(project, workspace.CONFIG_NAME, fmt.tprintf(`{{"odin_root": %q, "target": %q}}`, ODIN_ROOT, TARGET))
	resolver := testkit.open_resolver(project)
	defer testkit.close_resolver(resolver)
	for recorded in RECORDED {
		directory, _ := strings.replace(recorded.package_name, ":", "/", 1)
		report := semantics.compare_package(resolver, recorded.package_name, testkit.path_in(ODIN_ROOT, directory), TARGET)
		accepted := 0
		for aspect in semantics.Aspect {
			accepted += report.counts.accepted[aspect]
		}
		if !testing.expectf(t, report.problem == "" && report.counts.names > 0, "%s could not be compared: %s", recorded.package_name, report.problem) {
			continue
		}
		testing.expectf(
			t,
			len(report.differences) <= recorded.differences && accepted <= recorded.accepted,
			"%s: agreement dropped to %d differences and %d accepted ones, from %d and %d. `make semantics` lists them.",
			recorded.package_name,
			len(report.differences),
			accepted,
			recorded.differences,
			recorded.accepted,
		)
	}
}
