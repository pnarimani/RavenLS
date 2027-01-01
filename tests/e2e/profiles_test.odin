package e2e_tests

import "../testkit"
import "core:testing"

@(test)
only_code_that_no_profile_compiles_is_dimmed :: proc(t: ^testing.T) {
	client := start_server(t, `
=== main.odin
package game

when ODIN_OS == .Windows {
	handle: u64
}

when ODIN_OS == .FreeBSD {
	other: int
}

main :: proc() {}
=== ravenls.json5
{"target": "darwin_arm64", "profiles": {"shipped": {"target": "windows_amd64"}}}
`)
	defer stop_server(client)
	expect_diagnostics(client, `
package game

when ODIN_OS == .Windows {
	handle: u64
}

when ODIN_OS == .FreeBSD <hint: no profile compiles this|{
	other: int
}|>

main :: proc() {}
`)
}

@(test)
the_compiler_reports_what_only_another_profile_finds_wrong :: proc(t: ^testing.T) {
	client := start_server(t, `
=== main.odin
package game

when ODIN_OS == .Windows {
	handle: u64 = "no"
}

main :: proc() {}
=== ravenls.json5
{"target": "darwin_arm64", "profiles": {"shipped": {"target": "windows_amd64"}}}
`)
	defer stop_server(client)
	expect_diagnostics(client, `
package game

when ODIN_OS == .Windows {
	handle: u64 = <error: [shipped] |"no"|>
}

main :: proc() {}
`)
}

@(test)
half_typed_code_is_reported_once_however_many_profiles_see_it :: proc(t: ^testing.T) {
	client := start_server(t, `
=== main.odin
package game

x := y

main :: proc() {}
=== ravenls.json5
{"target": "darwin_arm64", "profiles": {"shipped": {"target": "windows_amd64"}}}
`)
	defer stop_server(client)
	expect_diagnostics(client, `
package game

x := <error: Undeclared name|y|>

main :: proc() {}
`)
	testkit.change_document(client, "main.odin", "package game\n\nx := \n\nmain :: proc() {}\n")
	expect_diagnostics(client, `
package game

x :<error: expected an operand|=|> 

mai<error: Expected ';', got :|n|> :: proc() {}
`)
}

@(test)
code_the_target_skips_is_answered_by_the_server :: proc(t: ^testing.T) {
	source := `
=== main.odin
package game

main :: proc() {
	when ODIN_OS == .Windows {
		op<|>en("title")
	}
}
=== window_windows.odin
package game

open :: proc(title: string) {}
=== ravenls.json5
{"target": "darwin_arm64"}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_hover(client, source, "open :: proc(title: string)")
}
