package e2e_tests

import "../testkit"
import "core:strings"
import "core:testing"

@(test)
hover_describes_a_procedure_of_the_core_library :: proc(t: ^testing.T) {
	source := `
package game

import "core:strings"

main :: proc() { strings.to_up<|>per("a") }
`
	client := start_server(t, source)
	defer stop_server(client)
	expect_hover(client, source, "to_upper :: proc(s: string")
	expect_hover(client, source, "From package `core:strings`")
	expect_hover(client, source, "**Inputs**")
}

@(test)
hover_reaches_library_code_built_for_a_root_package_without_main :: proc(t: ^testing.T) {
	source := `
=== specs/specs.odin
package specs

import "../lib"

check_the_specs :: proc() {
	_ = lib.wh<|>o
}
=== lib/a.odin
#+build-project-name specs
package lib

who :: 1
=== game/main.odin
package game

import "../lib"

main :: proc() {}
`
	config := strings.concatenate({"=== ravenls.json5\n", testkit.odin_root_config(testkit.fixture_root(context.temp_allocator)), "\n"}, context.temp_allocator)
	client := start_server(t, strings.concatenate({source, config}, context.temp_allocator))
	defer stop_server(client)
	expect_symbol_search(client, "check_the_specs", {"function specs.check_the_specs"})
	expect_hover(client, source, "who :: 1")
}
