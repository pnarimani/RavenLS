package unit_tests

import "core:fmt"
import "core:testing"

@(test)
branches_that_are_not_taken_are_greyed_out :: proc(t: ^testing.T) {
	expect_inactive(t, `
package main

when ODIN_OS == .Windows <off|{
	handle: u64
}|> else {
	handle: int
}

VERSION :: 3

when VERSION > 2 {
	new_way :: proc() {}
} <off|else when VERSION > 1 {
	old_way :: proc() {}
} else {
	ancient_way :: proc() {}
}|>

main :: proc() {
	when ODIN_ARCH == .arm64 <off|{
		arm()
	}|> else when ODIN_OS == .Linux {
		linux()
	} <off|else {
		other()
	}|>
	when size_of(int) == 4 do <off|narrow()|>
}

arm :: proc() {}
linux :: proc() {}
other :: proc() {}
narrow :: proc() {}
`)
}

@(test)
nothing_is_greyed_when_the_condition_cannot_be_decided :: proc(t: ^testing.T) {
	expect_inactive(t, `
package main

when ODIN_DEBUG {
	trace :: true
} else {
	trace :: false
}

when UNKNOWN_NAME == 1 {
	a :: 1
} else when false <off|{
	b :: 2
}|> else {
	c :: 3
}

generic :: proc(value: $T) {
	when size_of(T) > 4 {
		big()
	}
	when type_of(value) == int {
		int_only()
	}
	when ODIN_OS == .Windows <off|{
		windows()
	}|>
}

tests :: proc() {
	when ODIN_TEST {
		big()
	}
}

big :: proc() {}
int_only :: proc() {}
windows :: proc() {}
`)
}

@(test)
build_flags_and_defines_decide_conditions :: proc(t: ^testing.T) {
	expect_inactive(t, `=== ravenls.json5
{"odin_root": "@ROOT@", "target": "linux_amd64", "defines": {"FAST": true}, "check_flags": ["-debug", "-define:SLOW=true"]}
=== main.odin
package main

FAST_PATH :: #config(FAST, false)
SLOW_PATH :: #config(SLOW, false)
OTHER_PATH :: #config(OTHER, false)

when FAST_PATH {
} <off|else {
}|>

when SLOW_PATH {
} <off|else {
}|>

when OTHER_PATH <off|{
}|>

when !ODIN_DEBUG <off|{
}|>
`)
}

@(test)
files_that_the_target_leaves_out_are_greyed_as_a_whole :: proc(t: ^testing.T) {
	expect_inactive(t, `=== main.odin
package main
=== main_windows.odin
<off|package main

windows_only :: proc() {}|>
=== tagged.odin
<off|#+build darwin
package main|>
=== ignored.odin
<off|#+build ignore
package main|>
=== kept.odin
#+build linux, darwin
package main
`)
}

@(test)
a_build_choice_behind_a_constant_decides_nothing :: proc(t: ^testing.T) {
	expect_inactive(t, `=== main.odin
package main

import "base:intrinsics"
import "lib"

DEBUGGING :: ODIN_DEBUG
TRACK :: #config(TRACK, ODIN_DEBUG)
IS_TEST :: ODIN_TEST
NDEBUG :: !ODIN_DEBUG
CHECKS :: !ODIN_DISABLE_ASSERT
LEVEL :: 2 if ODIN_DEBUG else 1
Buffer :: [LEVEL * 4]u8
Traced :: distinct [LEVEL]u8

when ODIN_DEBUG {
	CHOSEN :: 1
} else {
	CHOSEN :: 2
}

when ODIN_TEST {
	Chosen :: distinct int
} else {
	Chosen :: distinct u8
}
TYPED: Chosen : 2

main :: proc() {
	LOCAL :: ODIN_DEBUG
	when DEBUGGING { a() }
	when TRACK { a() }
	when IS_TEST { a() }
	when NDEBUG { a() } else { b() }
	when CHECKS { a() } else { b() }
	when OTHER { a() }
	when lib.DEBUGGING { a() }
	when lib.SIZE == 4 { a() }
	when size_of(Buffer) > 4 { a() }
	when size_of(Traced) > 4 { a() }
	when len(Buffer{}) > 4 { a() }
	when CHOSEN == 1 { a() }
	when LOCAL { a() }
	when TYPED == 1 { a() }
	when intrinsics.has_target_feature("avx2") { a() } else { b() }
	when #config(X, ODIN_DEBUG) { a() }
	when ODIN_OPTIMIZATION_MODE == .None { a() } else { b() }
	when ODIN_BUILD_MODE == .Dynamic { a() }
	when .Address in ODIN_SANITIZER_FLAGS { a() }
	when ODIN_NO_CRT { a() }
	when ODIN_MINIMUM_OS_VERSION >= 12_00_00 { a() } else { b() }
	when ODIN_USE_SEPARATE_MODULES { a() } else { b() }
	when ODIN_WINDOWS_SUBSYSTEM == .Console { a() } else { b() }
	when ODIN_VALGRIND_SUPPORT { a() }
}

a :: proc() {}
b :: proc() {}
=== other.odin
package main

OTHER :: ODIN_DEBUG && ODIN_OS == .Linux
=== lib/lib.odin
package lib

DEBUGGING :: ODIN_DEBUG
SIZE :: size_of(Padded)
Padded :: [WIDTH]u8
WIDTH :: 8 if ODIN_DEBUG else 4
`)
}

@(test)
the_default_subtarget_greys_the_code_for_phones :: proc(t: ^testing.T) {
	expect_inactive(t, `=== main.odin
package main

import "lib"

PHONE :: ODIN_PLATFORM_SUBTARGET_IOS

when ODIN_PLATFORM_SUBTARGET_IOS <off|{
	phone :: 1
}|> else {
	desk :: 1
}

main :: proc() {
	when ODIN_PLATFORM_SUBTARGET == .iPhone <off|{
		a()
	}|>
	when PHONE <off|{
		a()
	}|>
	when lib.PHONE <off|{
		a()
	}|>
}

a :: proc() {}
=== lib/lib.odin
package lib

PHONE :: ODIN_PLATFORM_SUBTARGET_IOS
`)
}

@(test)
a_configured_subtarget_greys_the_code_for_other_systems :: proc(t: ^testing.T) {
	source := `=== main.odin
package main

when ODIN_PLATFORM_SUBTARGET_IOS {
	phone :: 1
} <off|else {
	desk :: 1
}|>

main :: proc() {
	when ODIN_PLATFORM_SUBTARGET != .Default {
	} <off|else {
		a()
	}|>
}

a :: proc() {}
=== ravenls.json5
`
	expect_inactive(t, fmt.tprint(source, `{"odin_root": "@ROOT@", "target": "darwin_arm64", "check_flags": ["-subtarget:iphone"]}`, sep = ""))
	expect_inactive(t, fmt.tprint(source, `{"odin_root": "@ROOT@", "target": "darwin_arm64:iphonesimulator"}`, sep = ""))
}

@(test)
a_half_typed_file_greys_nothing_new_for_the_subtarget :: proc(t: ^testing.T) {
	expect_inactive(t, `
package main

main :: proc() {
	when ODIN_PLATFORM_SUBTARGET_IOS <lingering|{
		x := 1
	}|>
	y := (
}
`)
	expect_inactive(t, `
package main

main :: proc() {
	when ODIN_PLATFORM_SUBTARGET == . {
		x := 1
	}
}
`)
}

@(test)
build_choices_that_do_not_matter_still_decide :: proc(t: ^testing.T) {
	expect_inactive(t, `=== main.odin
package main

import "lib"

IS_UNIX :: ODIN_OS == .Darwin || ODIN_OS == .Linux
Header :: struct { length: u32, next: ^Header }
Mode :: enum { Fast, Slow }

when IS_UNIX {
} <off|else {
}|>

when lib.IS_WINDOWS <off|{
}|>

when size_of(Header) > 4 && Mode.Slow != .Fast {
} <off|else {
}|>

when #config(FAST, false) <off|{
}|>

when #config(NAME, "none") == "none" {
} <off|else {
}|>

when #defined(Header) {
} <off|else {
}|>

when intrinsics_free(ODIN_ARCH_STRING) {
}

main :: proc() {
	when ODIN_ENDIAN == .Big <off|{
	}|>
}

intrinsics_free :: proc(name: string) -> bool { return true }
=== lib/lib.odin
package lib

IS_WINDOWS :: ODIN_OS == .Windows
`)
}

@(test)
a_declaration_with_a_syntax_error_gets_no_new_greying :: proc(t: ^testing.T) {
	expect_inactive(t, `
package main

when false <off|{
	a :: 1
}|>

broken :: proc() {
	when false <lingering|{
		x := 1
	}|>
	y := (
}
`)
	expect_inactive(t, `
package main

unclosed :: proc() {
	when ODIN_OS == .Windows <lingering|{
	windows()
}|>

live :: proc() {
	when ODIN_OS == .Windows <lingering|{
	}|> else {
		windows()
	}
}

windows :: proc() {}
`)
	expect_inactive(t, `
package main

main :: proc() {
	when false <lingering|{
		x := "abc
	}|> else {
		y := 1
	}
}
`)
	expect_inactive(t, `
package main

main :: proc() {
	when true {
		a := 1
	}
	when false && ( {
		b := 1
	}
	x := (
}
`)
}

@(test)
a_condition_that_depends_on_itself_decides_nothing :: proc(t: ^testing.T) {
	expect_inactive(t, `
package main

when !#defined(FALLBACK) {
	FALLBACK :: 1
} else {
	other :: 2
}
`)
}

@(test)
conditions_in_foreign_blocks_are_decided :: proc(t: ^testing.T) {
	expect_inactive(t, `
package main

foreign import libc "system:c"

foreign libc {
	when ODIN_OS == .Windows <off|{
		_getpid :: proc() -> i32 ---
	}|> else {
		getpid :: proc() -> i32 ---
	}
}
`)
}

@(test)
generic_procedures_grey_only_what_no_instance_compiles :: proc(t: ^testing.T) {
	expect_inactive(t, `
package main

generic :: proc(value: $T, sizes: [$N]int) {
	LIMIT :: 4
	when LIMIT > 8 <off|{
		never()
	}|>
	size :: size_of(T)
	when size > 4 {
		big()
	}
	when N > 4 {
		big()
	}
	local := value
	when type_of(local) == int {
		big()
	}
}

big :: proc() {}

never :: proc() {}
`)
}
