package e2e_tests

import "../testkit"
import "core:testing"

@(test)
the_binary_completes_a_path_that_is_being_typed :: proc(t: ^testing.T) {
	root := testkit.odin_root_config(testkit.fixture_root(context.temp_allocator))
	client := start_server(t, testkit.join_source("\n=== main.odin\npackage game\n=== shapes/shapes.odin\npackage shapes\n=== ravenls.json5\n", root, "\n"))
	defer stop_server(client)
	expect_symbol_search(client, "strings.to_upper", {"function strings.to_upper"})
	type_in_editor(client, `
=== main.odin
 package game
+
+import "sh
`)
	expect_completion_edit(client, "shapes", `
=== main.odin
 package game
 
-import "sh<|>
+import "shapes
`)
	type_in_editor(client, `
=== main.odin
 package game
 
-import "sh
+import "core:enc"
`)
	expect_completion_edit(client, "encoding/json", `
=== main.odin
 package game
 
-import "core:enc<|>"
+import "core:encoding/json"
`)
}
