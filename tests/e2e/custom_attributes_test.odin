package e2e_tests

import "../testkit"
import "core:testing"

@(test)
the_binary_solves_an_unknown_attribute_by_adding_it_to_the_settings :: proc(t: ^testing.T) {
	client := start_server(t, `
=== main.odin
package game

main :: proc() {}
`)
	defer stop_server(client)
	testkit.open_document(client, "main.odin", "package game\n\n@(serialized)\nState :: struct {}\n\nmain :: proc() {}\n")
	testkit.save_document(client, "main.odin")
	expect_diagnostics(client, `
=== main.odin
package game

@(<error: Unknown attribute element name 'serialized'|serialized|>)
State :: struct {}

main :: proc() {}
`)
	expect_command_fix(client, `Add custom attribute "serialized"`, `
=== main.odin
 package game

 @(serial<|>ized)
 State :: struct {}

 main :: proc() {}
=== ravenls.json5
+{
+	"custom_attributes": ["serialized"]
+}
`, solves = "Unknown attribute element name 'serialized'")
	expect_no_diagnostics(client, `
=== main.odin
package game

@(serialized)
State :: struct {}

main :: proc() {}
`)
}
