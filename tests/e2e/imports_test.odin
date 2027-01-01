package e2e_tests

import "../../src/lsp"
import "../testkit"
import "core:testing"

@(test)
the_binary_adds_sorts_and_removes_imports :: proc(t: ^testing.T) {
	root := testkit.odin_root_config(testkit.fixture_root(context.temp_allocator))
	client := start_server(t, testkit.join_source("\n=== main.odin\npackage game\n=== ravenls.json5\n", root, "\n"))
	defer stop_server(client)
	expect_symbol_search(client, "strings.to_upper", {"function strings.to_upper"})
	type_in_editor(client, `
=== main.odin
 package game
+
+import "vendor:raylib"
+import "core:fmt"
+
+main :: proc() { strings.to_upper("") }
`)
	expect_quick_fix(client, "Import \"core:strings\"", `
=== main.odin
 package game
 
 import "vendor:raylib"
 import "core:fmt"
+import "core:strings"
 
 main :: proc() { strings.<|>to_upper("") }
`)
	expect_source_action(client, lsp.SOURCE_ORGANIZE_IMPORTS, "Organize imports", `
=== main.odin
 package game<|>
 
-import "vendor:raylib"
 import "core:fmt"
+
+import "vendor:raylib"
 
 main :: proc() { strings.to_upper("") }
`)
	expect_source_action(client, lsp.SOURCE_REMOVE_UNUSED_IMPORTS, "Remove unused imports", `
=== main.odin
 package game<|>
 
-import "vendor:raylib"
-import "core:fmt"
-
 main :: proc() { strings.to_upper("") }
`)
}

@(test)
the_binary_solves_errors_of_the_compiler_with_imports :: proc(t: ^testing.T) {
	client := start_server(t, `
=== main.odin
package game

import "core:os"

main :: proc() { fmt.println(1) }
=== ravenls.json5
{"check_flags": ["-vet-unused-imports"]}
`)
	defer stop_server(client)
	expect_symbol_search(client, "fmt.register_user_formatter", {"function fmt.register_user_formatter", "enum fmt.Register_User_Formatter_Error"})
	expect_diagnostics(client, `
=== main.odin
package game

import <error: declared but not used|"core:os"|>

main :: proc() { <error: Undeclared name|fmt|>.println(1) }
`)
	expect_quick_fix(client, `Remove unused import "core:os"`, `
=== main.odin
 package game
 
-import "core:<|>os"
-
 main :: proc() { fmt.println(1) }
`, solves = "'os' declared but not used")
	expect_quick_fix(client, `Import "core:fmt"`, `
=== main.odin
 package game
 
+import "core:fmt"
 import "core:os"
 
 main :: proc() { <|>fmt.println(1) }
`, solves = "Undeclared name: fmt")
}
