package e2e_tests

import "../testkit"
import "core:testing"

@(test)
code_the_target_leaves_out_is_greyed_next_to_errors :: proc(t: ^testing.T) {
	client := start_server(t, `
package main

when ODIN_OS_STRING == "plan9" {
	handle: u64
} else {
	handle: int
}

main :: proc() {
	missing()
}
`)
	defer stop_server(client)
	expect_diagnostics(client, `
package main

when ODIN_OS_STRING == "plan9" <hint: not compiled for|{
	handle: u64
}|> else {
	handle: int
}

main :: proc() {
	<error: Undeclared name|missing|>()
}
`)
	testkit.type_in_editor(client, ` package main
 
-when ODIN_OS_STRING == "plan9" {
+when ODIN_OS_STRING != "plan9" {
 	handle: u64
 } else {
 	handle: int
 }
 
 main :: proc() {
-	missing()
 }
`)
	expect_diagnostics(client, `
package main

when ODIN_OS_STRING != "plan9" {
	handle: u64
} <hint: not compiled for|else {
	handle: int
}|>

main :: proc() {
}
`)
}

@(test)
greyed_code_does_not_blink_when_several_places_change_at_once :: proc(t: ^testing.T) {
	client := start_server(t, `
package main

first := 1

when ODIN_OS_STRING == "plan9" {
	handle: u64
}

main :: proc() {
	first = 2
}
`)
	defer stop_server(client)
	expect_diagnostics(client, `
package main

first := 1

when ODIN_OS_STRING == "plan9" <hint: not compiled for|{
	handle: u64
}|>

main :: proc() {
	first = 2
}
`)
	testkit.type_in_editor(client, ` package main
 
-first := 1
+count := 1
 
-when ODIN_OS_STRING == "plan9" {
-	handle: u64
+when true {
+	when ODIN_OS_STRING == "plan9" {
+		handle: u64
+	}
 }
 
 main :: proc() {
-	first = 2
+	count = 2
 }
`)
	testkit.expect_diagnostics_throughout(client, `
package main

count := 1

when true {
	when ODIN_OS_STRING == "plan9" <hint: not compiled for|{
		handle: u64
	}|>
}

main :: proc() {
	count = 2
}
`)
}

@(test)
active_code_does_not_stay_greyed_under_a_syntax_error :: proc(t: ^testing.T) {
	client := start_server(t, `
package main

main :: proc() {
	when ODIN_OS_STRING == "plan9" {
		a := 1
	}
	b := (1 + 2
}
`)
	defer stop_server(client)
	testkit.type_in_editor(client, ` package main
 
 main :: proc() {
 	when ODIN_OS_STRING == "plan9" {
 		a := 1
 	}
-	b := (1 + 2
+	b := (1 + 2)
 }
`)
	expect_diagnostics(client, `
package main

main :: proc() {
	when ODIN_OS_STRING == "plan9" <hint: not compiled for|{
		a := 1
	}|>
	b := (1 + 2)
}
`)
	testkit.type_in_editor(client, ` package main
 
 main :: proc() {
 	when ODIN_OS_STRING == "plan9" {
 		a := 1
 	}
-	b := (1 + 2)
+	b := (1 + 2
 }
`)
	expect_diagnostics(client, `
package main

main :: proc() {
	when ODIN_OS_STRING == "plan9" <hint: not compiled for|{
		a := 1
	}|>
	b := (1 + 2
<error: expected ')'|}|>
`)
	testkit.type_in_editor(client, ` package main
 
 main :: proc() {
-	when ODIN_OS_STRING == "plan9" {
+	when ODIN_OS_STRING != "plan9" {
 		a := 1
 	}
 	b := (1 + 2
 }
`)
	expect_diagnostics(client, `
package main

main :: proc() {
	when ODIN_OS_STRING != "plan9" {
		a := 1
	}
	b := (1 + 2
<error: expected ')'|}|>
`)
}

@(test)
greying_can_be_switched_off :: proc(t: ^testing.T) {
	client := start_server(t, `=== main.odin
package main

when ODIN_OS_STRING == "plan9" {
	handle: u64
}

main :: proc() {
	missing()
}
=== ravenls.json5
{"grey_inactive_code": false}
`)
	defer stop_server(client)
	expect_diagnostics(client, `=== main.odin
package main

when ODIN_OS_STRING == "plan9" {
	handle: u64
}

main :: proc() {
	<error: Undeclared name|missing|>()
}
`)
}

@(test)
greying_follows_a_constant_typed_in_another_package :: proc(t: ^testing.T) {
	client := start_server(t, `=== main.odin
package main

import "lib"

when lib.FAST {
	fast :: true
}
when ODIN_OS_STRING == "plan9" {
	never :: true
}
=== lib/lib.odin
package lib

FAST :: false
`)
	defer stop_server(client)
	expect_diagnostics(client, `=== main.odin
package main

import "lib"

when lib.FAST <hint: not compiled for|{
	fast :: true
}|>
when ODIN_OS_STRING == "plan9" <hint: not compiled for|{
	never :: true
}|>
=== lib/lib.odin
package lib

FAST :: false
`)
	testkit.open_document(client, "lib/lib.odin", "package lib\n\nFAST :: false\n")
	testkit.type_in_editor(client, `=== lib/lib.odin
 package lib
 
-FAST :: false
+FAST :: true
`)
	expect_diagnostics(client, `=== main.odin
package main

import "lib"

when lib.FAST {
	fast :: true
}
when ODIN_OS_STRING == "plan9" <hint: not compiled for|{
	never :: true
}|>
=== lib/lib.odin
package lib

FAST :: true
`)
}

@(test)
greying_stays_while_a_brace_is_missing :: proc(t: ^testing.T) {
	client := start_server(t, `
package main

main :: proc() {
	when ODIN_OS_STRING == "plan9" {
		plan9()
	}
}

plan9 :: proc() {}
`)
	defer stop_server(client)
	expect_diagnostics(client, `
package main

main :: proc() {
	when ODIN_OS_STRING == "plan9" <hint: not compiled for|{
		plan9()
	}|>
}

plan9 :: proc() {}
`)
	testkit.type_in_editor(client, ` package main
 
 main :: proc() {
+	when ODIN_OS_STRING != "plan9" {
 	when ODIN_OS_STRING == "plan9" {
 		plan9()
 	}
 }
 
 plan9 :: proc() {}
`)
	expect_diagnostics(client, `
package main

main :: proc() {
	when ODIN_OS_STRING != "plan9" {
	when ODIN_OS_STRING == "plan9" <hint: not compiled for|{
		plan9()
	}|>
}
plan9 :: proc() {}
<error: expected '}'||>`)
}

@(test)
greying_follows_a_file_changed_on_disk :: proc(t: ^testing.T) {
	client := start_server(t, `=== main.odin
package main

import "lib"

when lib.FAST {
	fast :: true
}
when ODIN_OS_STRING == "plan9" {
	never :: true
}
=== lib/lib.odin
package lib

FAST :: false
`)
	defer stop_server(client)
	expect_diagnostics(client, `=== main.odin
package main

import "lib"

when lib.FAST <hint: not compiled for|{
	fast :: true
}|>
when ODIN_OS_STRING == "plan9" <hint: not compiled for|{
	never :: true
}|>
`)
	testkit.change_on_disk(client, "lib/lib.odin", "package lib\n\nFAST :: true\n")
	expect_diagnostics(client, `=== main.odin
package main

import "lib"

when lib.FAST {
	fast :: true
}
when ODIN_OS_STRING == "plan9" <hint: not compiled for|{
	never :: true
}|>
`)
}

@(test)
greying_follows_the_settings :: proc(t: ^testing.T) {
	client := start_server(t, `=== main.odin
package main

when ODIN_OS_STRING == "windows" {
	windows :: true
}
when ODIN_OS_STRING == "plan9" {
	never :: true
}
=== ravenls.json5
{"target": "linux_amd64"}
`)
	defer stop_server(client)
	expect_diagnostics(client, `=== main.odin
package main

when ODIN_OS_STRING == "windows" <hint: not compiled for linux_amd64|{
	windows :: true
}|>
when ODIN_OS_STRING == "plan9" <hint: not compiled for linux_amd64|{
	never :: true
}|>
`)
	testkit.change_on_disk(client, "ravenls.json5", `{"target": "windows_amd64"}`)
	expect_diagnostics(client, `=== main.odin
package main

when ODIN_OS_STRING == "windows" {
	windows :: true
}
when ODIN_OS_STRING == "plan9" <hint: not compiled for windows_amd64|{
	never :: true
}|>
`)
}

@(test)
code_for_phones_is_greyed_until_the_subtarget_is_one :: proc(t: ^testing.T) {
	client := start_server(t, `=== main.odin
package main

main :: proc() {
	when ODIN_PLATFORM_SUBTARGET_IOS {
		phone()
	}
}
=== phone.odin
#+build darwin:iphone, darwin:iphonesimulator
package main

phone :: proc() {}
=== ravenls.json5
{"target": "darwin_arm64"}
`)
	defer stop_server(client)
	expect_diagnostics(client, `=== main.odin
package main

main :: proc() {
	when ODIN_PLATFORM_SUBTARGET_IOS <hint: not compiled for|{
		phone()
	}|>
}
`)
	testkit.type_in_editor(client, ` package main
 
 main :: proc() {
 	when ODIN_PLATFORM_SUBTARGET_IOS {
 		phone()
 	}
+	half := (
 }
`)
	expect_diagnostics(client, `=== main.odin
package main

main :: proc() {
	when ODIN_PLATFORM_SUBTARGET_IOS <hint: not compiled for|{
		phone()
	}|>
	half := (
<error: expected an operand|<error: expected ')', got '}'|}|>|>
`)
	testkit.change_on_disk(client, "ravenls.json5", `{"target": "darwin_arm64", "check_flags": ["-subtarget:iphone"]}`)
	expect_diagnostics(client, `=== main.odin
package main

main :: proc() {
	when ODIN_PLATFORM_SUBTARGET_IOS {
		phone()
	}
	half := (
<error: expected an operand|<error: expected ')', got '}'|}|>|>
`)
}
