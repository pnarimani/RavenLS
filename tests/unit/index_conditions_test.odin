package unit_tests

import "../../src/index"
import "../../src/workspace"
import "core:strings"
import "core:testing"

@(private = "file")
expect_names :: proc(t: ^testing.T, source: string, expected: []string, target := "linux_amd64", defines: []workspace.Define = nil, loc := #caller_location) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, source, index_settings(target, defines), loc)
	defer stop_index(indexed)
	names := make([dynamic]string)
	for found in index.declarations_in_package(indexed.snapshot, WORKSPACE) {
		append(&names, strings.concatenate({found.name, " ?"}) if .Conditional in found.flags else found.name)
	}
	expect_lines(t, names[:], expected, loc)
}

@(test)
only_the_branch_for_the_target_is_indexed :: proc(t: ^testing.T) {
	source := `
package game

when ODIN_OS == .Windows {
	on_windows :: 1
} else when ODIN_OS == .Linux && ODIN_ARCH == .amd64 {
	on_linux :: 1
} else {
	elsewhere :: 1
}
when !(ODIN_OS != .Darwin) || ODIN_OS_STRING == "windows" {
	on_mac_or_windows :: 1
}
`
	expect_names(t, source, {"on_linux"})
	expect_names(t, source, {"on_windows", "on_mac_or_windows"}, target = "windows_amd64")
	expect_names(t, source, {"elsewhere", "on_mac_or_windows"}, target = "darwin_arm64")
}

@(test)
defines_choose_a_branch :: proc(t: ^testing.T) {
	source := `
package game

CHEATS :: #config(CHEATS, false)
LEVELS :: #config(LEVELS, 3)
when CHEATS { fly :: proc() {} }
when LEVELS > 5 { boss :: 1 }
when #config(MODE, "slow") == "fast" { hurry :: 1 }
`
	expect_names(t, source, {"CHEATS", "LEVELS"})
	expect_names(t, source, {"CHEATS", "LEVELS", "fly", "boss", "hurry"}, defines = {{"CHEATS", "true"}, {"LEVELS", "6"}, {"MODE", "fast"}})
}

@(test)
every_branch_of_an_unclear_condition_is_kept_and_marked :: proc(t: ^testing.T) {
	expect_names(t, `
package game

when size_of(rawptr) == 8 { wide :: 1 } else { narrow :: 1 }
when ODIN_OS == .Windows && size_of(rawptr) == 8 { impossible :: 1 }
when ODIN_OS == .Linux || size_of(rawptr) == 8 { certain :: 1 }
when LOOP { looped :: 1 }
LOOP :: LOOP
`, {"wide ?", "narrow ?", "certain", "looped ?", "LOOP"})
}

@(test)
a_file_for_another_target_adds_no_names :: proc(t: ^testing.T) {
	expect_names(t, "#+build windows\npackage game\n\nheal :: 1\n", {})
	expect_names(t, "#+build windows, linux arm64\npackage game\n\nheal :: 1\n", {})
	expect_names(t, "#+build !windows\npackage game\n\nheal :: 1\n", {"heal"})
	expect_names(t, "#+ignore\npackage game\n\nheal :: 1\n", {})
}

@(test)
constants_that_double_at_every_step_end_quickly :: proc(t: ^testing.T) {
	expect_names(t, `
package game

when A { heal :: 1 }
A :: B == B
B :: C == C
C :: D == D
D :: E == E
E :: F == F
F :: G == G
G :: H == H
H :: I == I
I :: J == J
J :: K == K
K :: L == L
L :: true
`, {"heal ?", "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L"})
}
