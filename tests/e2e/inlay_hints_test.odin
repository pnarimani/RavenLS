package e2e_tests

import "core:testing"

@(test)
inlay_hints_show_types_and_parameter_names :: proc(t: ^testing.T) {
	source := `
package main

import "core:strings"

repeat :: proc(text: string, count: int) -> string {
	return strings.repeat(text, count)
}

main :: proc() {
	line := repeat("-", 3)
	_ = line
}
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_hints(client, `
package main

import "core:strings"

repeat :: proc(text: string, count: int) -> string {
	return strings.repeat(text, count)
}

main :: proc() {
	line«: string» := repeat(«text:»"-", «count:»3)
	_ = line
}
`)
}
