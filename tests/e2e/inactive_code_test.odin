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
greying_can_be_switched_off :: proc(t: ^testing.T) {
	client := start_server(t, `=== main.odin
package main

when ODIN_OS_STRING == "plan9" {
	handle: u64
}

main :: proc() {
	missing()
}
=== odinls.json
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
