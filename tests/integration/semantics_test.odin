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
	unverified:   int,
	accepted:     [semantics.Reason]int,
}

@(private = "file")
TARGET :: "darwin_arm64"

@(private = "file", rodata)
RECORDED := []Agreement {
	{"base:sanitizer", 0, 0, #partial {}},
	{"core:strings", 0, 7, #partial {.Shortened_Text = 15, .Compound_Constant = 4, .Type_Style = 26}},
	{"core:slice", 0, 12, #partial {.Constant_Parameter = 2, .Generic_Instance = 43, .Type_Style = 54}},
	{"core:mem", 0, 12, #partial {.Generic_Instance = 43, .Type_Style = 78}},
	{"core:mem/virtual", 0, 2, #partial {.Generic_Instance = 17, .Type_Style = 19}},
	{"core:fmt", 0, 169, #partial {.Switch_Variable = 2, .Generic_Instance = 2, .Type_Style = 191}},
	{"core:reflect", 0, 584, #partial {.Switch_Variable = 8, .Generic_Instance = 2, .Type_Style = 399}},
	{"core:encoding/json", 0, 313, #partial {.Switch_Variable = 6, .Type_Style = 143}},
	{"core:container/small_array", 0, 0, #partial {.Constant_Parameter = 39, .Type_Style = 3}},
	{"core:container/xar", 0, 1, #partial {.Constant_Parameter = 76, .Generic_Instance = 14, .Type_Style = 24}},
	{"core:sync", 0, 25, #partial {.Type_Style = 5}},
	{"core:net", 0, 134, #partial {.Compound_Constant = 14, .Type_Style = 60, .Generic_Alias = 2}},
	{"core:os", 0, 15, #partial {.Type_Style = 66}},
	{"core:math/linalg", 7, 877, #partial {.Constant_Parameter = 186, .Generic_Instance = 369, .Number_Format = 3, .Type_Style = 329}},
	{"core:math/cmplx", 10, 0, #partial {.Number_Format = 1}},
	{"core:simd", 1, 79, #partial {.Constant_Parameter = 38, .Generic_Instance = 50, .Type_Style = 18}},
	{"core:hash/xxhash", 1, 15, #partial {.Generic_Instance = 54, .Compound_Constant = 11, .Type_Style = 23}},
	{"core:compress/deflate", 0, 58, #partial {.Generic_Instance = 2, .Generic_Member = 1015, .Argument_Value = 3, .Compound_Constant = 1, .Type_Style = 45}},
	{"core:crypto/sha2", 0, 24, #partial {.Generic_Member = 188, .Shortened_Text = 1, .Type_Style = 2}},
	{"core:odin/ast", 0, 605, #partial {.Generic_Instance = 13, .Type_Style = 796}},
	{"vendor:box3d", 0, 1, #partial {.Number_Format = 2, .Compound_Constant = 2, .Type_Style = 108}},
	{"vendor:raylib", 0, 0, #partial {.Variadic_List = 1, .Compound_Constant = 26, .Type_Style = 74}},
	{"vendor:sdl3", 8, 16, #partial {.Variadic_List = 7, .Shortened_Text = 99, .Type_Style = 93}},
	{"vendor:OpenEXRCore", 0, 0, #partial {.Compound_Constant = 3, .Type_Style = 46}},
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
		if !testing.expectf(t, report.problem == "" && report.counts.names > 0, "%s could not be compared: %s", recorded.package_name, report.problem) {
			continue
		}
		testing.expectf(t, len(report.differences) <= recorded.differences, "%s: %d differences, %d are recorded. `make semantics` lists them.", recorded.package_name, len(report.differences), recorded.differences)
		unverified := report.counts.unverified[.Type]
		testing.expectf(t, unverified <= recorded.unverified, "%s: %d types without an answer from the compiler, %d are recorded", recorded.package_name, unverified, recorded.unverified)
		for count, reason in report.accepted {
			testing.expectf(t, count <= recorded.accepted[reason], "%s: %d accepted differences of %v, %d are recorded: %s", recorded.package_name, count, reason, recorded.accepted[reason], semantics.ACCEPTED[reason].reason)
		}
	}
}
