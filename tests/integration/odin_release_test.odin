package integration_tests

import "core:strings"
import "core:testing"

@(private = "file")
NEW_SYNTAX :: `
package game

import "base:intrinsics"
import "base:runtime"

Base :: struct { id: int, name: string }
Entity :: struct { using base: Base, tag: int }
LIMITS :: Entity{tag = 4}

main :: proc() {
	values: [LIMITS.tag * 2]f32
	#unroll(2, tail = .Loop) for &value, i, lane in values {
		value = f32(i + lane)
	}
	read: proc(v: type_of(values))
	entity := Entity{id = 1, name = "a"}
	other := Entity{id = 1, tag = 2}
	_, _, _ = read, entity, other
}
`

@(private = "file")
at :: proc(before, after: string) -> string {
	marked := strings.concatenate({before, "<|>", after}, context.temp_allocator)
	source, _ := strings.replace(NEW_SYNTAX, strings.concatenate({before, after}, context.temp_allocator), marked, 1, context.temp_allocator)
	return source
}

@(test)
the_server_understands_the_newest_syntax_beside_the_libraries :: proc(t: ^testing.T) {
	expect_hover(t, at("value = f32(i + lan", "e)"), "lane: int")
	expect_hover(t, at("read: proc(v: type_of(val", "ues))"), "values: [LIMITS.tag * 2]f32")
	expect_completions(t, at("tail = .", "Loop)"), {"Loop", "Unrolled", "None"})
	expect_completions(t, at("Entity{id = 1, ", "tag = 2}"), {"name", "tag"}, {"id", "base"})
	client := start_server(t, NEW_SYNTAX)
	defer stop_server(client)
	expect_no_diagnostics(client, NEW_SYNTAX)
}

@(test)
the_server_reads_the_uefi_parts_of_the_libraries :: proc(t: ^testing.T) {
	source := `
=== ravenls.json
{"target": "uefi_amd64"}
=== main.odin
package game

import "base:runtime"

main :: proc() {
	convention: runtime.Calling_Convention = .CO<|>M
	_ = convention
}
`
	expect_hover(t, source, "COM")
}
