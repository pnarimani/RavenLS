package e2e_tests

import "core:testing"

@(test)
the_binary_reads_the_syntax_of_the_latest_release :: proc(t: ^testing.T) {
	source := `
package game

Base :: struct { id: int }
Entity :: struct { using base: Base, tag: int }
LIMITS :: Entity{tag = 4}

main :: proc() {
	values: [LIMITS.tag]f32
	#unroll(2) for value, i, lane in values {
		_ = lan<|>e
	}
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_hover(client, source, "lane: int")
	expect_no_diagnostics(client, source)
}

@(test)
the_binary_completes_promoted_fields_in_a_literal :: proc(t: ^testing.T) {
	source := "\npackage game\n\nBase :: struct { id: int }\nEntity :: struct { using base: Base, tag: int }\n\nmain :: proc() {\n\t_ = Entity{<|>}\n}\n"
	client := start_server(t, source)
	defer stop_server(client)
	expect_completions(client, source, {"id", "tag", "base"})
}
