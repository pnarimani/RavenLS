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
	for found in index.declarations_in_package(indexed.snapshot, at(WORKSPACE)) {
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

when #exists("game.txt") { found :: 1 } else { missing :: 1 }
when ODIN_OS == .Windows && #exists("game.txt") { impossible :: 1 }
when ODIN_OS == .Linux || #exists("game.txt") { certain :: 1 }
when LOOP { looped :: 1 }
LOOP :: LOOP
`, {"found ?", "missing ?", "certain", "looped ?", "LOOP"})
}

@(test)
a_file_for_another_target_adds_no_names :: proc(t: ^testing.T) {
	expect_names(t, "#+build windows\npackage game\n\nheal :: 1\n", {})
	expect_names(t, "#+build windows, linux arm64\npackage game\n\nheal :: 1\n", {})
	expect_names(t, "#+build !windows\npackage game\n\nheal :: 1\n", {"heal"})
	expect_names(t, "#+ignore\npackage game\n\nheal :: 1\n", {})
}

@(test)
a_file_tagged_for_a_project_keeps_its_names_as_any_program_may_import_it :: proc(t: ^testing.T) {
	expect_names(t, "#+build-project-name other\npackage game\n\nheal :: 1\n", {"heal"})
	expect_names(t, "#+build-project-name !work\npackage game\n\nheal :: 1\n", {"heal"})
}

@(test)
the_variant_in_a_build_tag_is_compared_like_the_compiler_does_it :: proc(t: ^testing.T) {
	names_of :: proc(t: ^testing.T, tag: string, expected: []string, loc := #caller_location) {
		expect_names(t, strings.concatenate({"#+build ", tag, "\npackage game\n\nheal :: 1\n"}, context.temp_allocator), expected, "darwin_arm64", loc = loc)
	}
	names_of(t, "darwin:default", {"heal"})
	names_of(t, "darwin:generic", {"heal"})
	names_of(t, "!darwin:iphone", {"heal"})
	names_of(t, "darwin:ios, darwin", {"heal"})
	names_of(t, "darwin // not for windows", {"heal"})
	names_of(t, "darwin:ios", {})
	names_of(t, "!darwin:default", {})
	names_of(t, "linux, darwin:iphone", {})
	names_of(t, "linux,", {})
}

@(test)
a_comment_is_not_a_build_tag :: proc(t: ^testing.T) {
	expect_names(t, "//+build windows\npackage game\n\nheal :: 1\n", {"heal"})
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

@(test)
constants_of_the_compiler_choose_a_branch :: proc(t: ^testing.T) {
	source := `
package game

when ODIN_DEBUG { debug :: 1 } else { release :: 1 }
when size_of(rawptr) == 8 { wide_pointer :: 1 } else { narrow_pointer :: 1 }
when size_of(int) == 4 { narrow_int :: 1 }
when size_of(builtin.u16) != 2 { odd_number :: 1 }
when ODIN_ENDIAN == .Big || ODIN_ENDIAN_STRING != "little" { big :: 1 }
when ODIN_DEFAULT_TO_NIL_ALLOCATOR { no_memory :: 1 }
when ODIN_PLATFORM_SUBTARGET_IOS { phone :: 1 }
when ODIN_USE_SEPARATE_MODULES { modules :: 1 }
`
	expect_names(t, source, {"release", "wide_pointer", "modules"})
	expect_names(t, source, {"release", "narrow_pointer", "narrow_int"}, target = "js_wasm32")
	expect_names(t, source, {"release", "narrow_pointer"}, target = "js_wasm64p32")
	expect_names(t, source, {"release", "wide_pointer", "no_memory", "modules"}, target = "freestanding_arm64")
}

@(test)
flags_for_the_compiler_choose_a_branch :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	settings := index_settings("darwin_arm64")
	settings.check_flags = {"-vet", "-debug", "-subtarget:iphone"}
	indexed := start_index(t, "package game\n\nwhen ODIN_DEBUG { debug :: 1 }\nwhen ODIN_PLATFORM_SUBTARGET == .iPhone { phone :: 1 } else { desk :: 1 }\nwhen ODIN_DISABLE_ASSERT { careless :: 1 }\n", settings)
	defer stop_index(indexed)
	names := make([dynamic]string)
	for found in index.declarations_in_package(indexed.snapshot, at(WORKSPACE)) {
		append(&names, found.name)
	}
	expect_lines(t, names[:], {"debug", "phone"})
}

@(test)
constants_that_depend_on_a_choice_are_known :: proc(t: ^testing.T) {
	source := `
package game

when ODIN_OS == .Windows { SUPPORTED :: false } else { SUPPORTED :: true }
LIB :: "game.lib" when ODIN_OS == .Windows else "game.a" when ODIN_OS == .Linux else ""
when SUPPORTED { supported :: 1 }
when LIB != "" { linked :: 1 } else { missing :: 1 }
`
	expect_names(t, source, {"SUPPORTED", "LIB", "supported", "linked"})
	expect_names(t, source, {"SUPPORTED", "LIB", "supported", "missing"}, target = "darwin_arm64")
}

@(test)
only_one_of_two_branches_can_declare_a_name :: proc(t: ^testing.T) {
	expect_names(t, `
package game

when #exists("a") {
	heal :: proc() {}
	first :: 1
} else when #exists("b") {
	heal :: proc(amount: int) {}
	second :: 1
} else {
	heal :: proc(amount: f32) {}
	second :: 2
	third :: 1
}
when #exists("c") {
	heal :: proc() {}
}
`, {"heal ?", "first ?", "second ?", "third ?", "heal ?"})
}

@(test)
what_a_flag_leaves_out_is_kept_apart_and_marked :: proc(t: ^testing.T) {
	source := `
package game

TRACING :: #config(TRACING, false)
when ODIN_DEBUG { debug_only :: 1; both :: 1 } else { release_only :: 1; both :: 2 }
when TRACING { traced :: 1 }
when ODIN_OS == .Windows && ODIN_DEBUG { never_here :: 1 }
when ODIN_OS == .Linux || ODIN_DEBUG { always_here :: 1 }
when ODIN_NO_RTTI { without_types :: 1 } else { with_types :: 1 }
when SOMEWHERE_ELSE { unresolved :: 1 }
`
	context.allocator = context.temp_allocator
	indexed := start_index(t, source)
	defer stop_index(indexed)
	expected := []string{"TRACING", "release_only gated", "both", "debug_only untaken", "traced untaken", "always_here", "with_types", "unresolved gated"}
	names := make([dynamic]string)
	for found in index.declarations_in_package(indexed.snapshot, at(WORKSPACE), with_untaken = true) {
		mark := " untaken" if .Untaken in found.flags else " gated" if .Gated in found.flags else ""
		append(&names, strings.concatenate({found.name, mark}))
	}
	expect_lines(t, names[:], expected)
	for found in index.declarations_in_package(indexed.snapshot, at(WORKSPACE)) {
		testing.expectf(t, .Untaken not_in found.flags, "%s is found although this build leaves it out", found.name)
	}
}

@(test)
only_what_some_system_could_lack_is_marked_as_restricted :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	sources := []struct {code: string, expected: []string} {
		{"package game\n\nplain :: 1\nwhen ODIN_OS == .Linux { on_linux :: 1 } else { elsewhere :: 1 }\nforeign lib { outside :: proc() --- }\n", {"plain", "on_linux restricted", "outside"}},
		{"#+build !windows\npackage game\n\ntagged :: 1\n", {"tagged restricted"}},
		{"#+private\npackage game\n\nhidden :: 1\n", {"hidden"}},
	}
	for source in sources {
		indexed := start_index(t, source.code)
		defer stop_index(indexed)
		names := make([dynamic]string)
		for found in index.declarations_in_package(indexed.snapshot, at(WORKSPACE)) {
			append(&names, strings.concatenate({found.name, " restricted" if .Restricted in found.flags else ""}))
		}
		expect_lines(t, names[:], source.expected)
	}
}

@(test)
a_declaration_that_some_system_could_lack_is_found_by_its_name :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, "package game\n\nplain :: 1\nwhen ODIN_OS == .Linux { placed :: 1 } else { placed :: 2 }\n")
	defer stop_index(indexed)
	testing.expect_value(t, len(index.restricted_declarations_named(indexed.snapshot, at(WORKSPACE), "placed")), 1)
	testing.expect_value(t, len(index.restricted_declarations_named(indexed.snapshot, at(WORKSPACE), "plain")), 0)
	testing.expect_value(t, len(index.restricted_declarations_named(indexed.snapshot, at(WORKSPACE), "absent")), 0)
}

