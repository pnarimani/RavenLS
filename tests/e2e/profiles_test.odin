package e2e_tests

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
=== ravenls.json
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
