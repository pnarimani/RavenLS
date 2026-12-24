package unit_tests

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
	expect_inactive(t, `=== odinls.json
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
