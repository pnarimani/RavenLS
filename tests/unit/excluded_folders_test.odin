package unit_tests

import "../testkit"
import "core:testing"

@(private = "file")
PROJECT :: `
=== start.odin
package start
=== shapes/shapes.odin
package shapes

area :: proc() {}
=== build/copies/copies.odin
package copies

area :: proc() {}
`

@(private = "file")
SETTINGS :: `"exclude": ["build"]`

@(test)
excluded_folders_are_never_offered :: proc(t: ^testing.T) {
	client := start_indexed_server(t, PROJECT, SETTINGS)
	defer testkit.disconnect(client)
	expect_symbol_search(client, "area", {"function shapes.area"})
	expect_completions(client, "=== a.odin\npackage start\n\nimport \"<|>\"\n", {"shapes"}, {"build/copies"})
	expect_no_completions(client, "=== b.odin\npackage start\n\nimport \"build/<|>\"\n")
	expect_no_code_action(client, `Import "build/copies"`, "=== c.odin\npackage start\n\nmain :: proc() { cop<|>ies.area() }\n")
}

@(test)
paths_into_excluded_folders_still_link :: proc(t: ^testing.T) {
	expect_links(t, `
=== main.odin
package start

import "<link: build/copies/copies.odin|build/copies|>"
CODE :: #load("<link: build/copies/copies.odin|build/copies/copies.odin|>")
=== build/copies/copies.odin
package copies
`, settings = SETTINGS)
}
