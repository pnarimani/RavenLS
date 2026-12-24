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
