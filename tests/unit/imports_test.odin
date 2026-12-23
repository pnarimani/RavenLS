package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:testing"

@(private = "file")
ORGANIZE :: "Organize imports"

@(private = "file")
REMOVE_ALL :: "Remove unused imports"

@(test)
organizing_sorts_and_groups_imports_and_drops_duplicates :: proc(t: ^testing.T) {
	expect_source_action(t, lsp.SOURCE_ORGANIZE_IMPORTS, ORGANIZE, `
 package game<|>
 
-import "../shapes"
-import "vendor:raylib"
-import "core:strings"
-import "engine:render"
-import "core:strings"
-import "base:runtime"
+import "base:runtime"
 import "core:fmt"
+import "core:strings"
+
+import "vendor:raylib"
+
+import "engine:render"
+
+import "../shapes"
 
 main :: proc() {}
`)
}

@(test)
organizing_keeps_comments_attributes_and_names_with_their_import :: proc(t: ^testing.T) {
	expect_source_action(t, lsp.SOURCE_ORGANIZE_IMPORTS, ORGANIZE, `
 package game<|>
 
-import "core:strings" // for names
-// draws
-// everything
-import rl "vendor:raylib"
-@(require)
-import _ "core:mem"
+@(require)
+import _ "core:mem"
+import str "core:strings"
+import "core:strings" // for names
 
-import str "core:strings"
+// draws
+// everything
+import rl "vendor:raylib"
`)
}

@(test)
organizing_does_not_touch_what_it_cannot_move_safely :: proc(t: ^testing.T) {
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nimport \"core:fmt\"\nimport \"core:strings\"\n\nimport \"../shapes\"\n")
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nimport \"core:strings\"; import \"core:fmt\"\n")
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nimport \"core:strings\"\nimport \"core:\n")
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nmain :: proc() {}\n")
}

@(test)
organizing_leaves_section_comments_and_other_declarations_in_place :: proc(t: ^testing.T) {
	expect_source_action(t, lsp.SOURCE_ORGANIZE_IMPORTS, ORGANIZE, `
 package game<|>
 
-import "core:strings"
 import "core:fmt"
+import "core:strings"
 
 // Tools
 
-import "core:os"
 import "core:mem"
+import "core:os"
 
 LIMIT :: 10
 
 import "core:bytes"
`)
}

@(private = "file")
UNUSED :: `
 package game<|>
 
-import "core:fmt"
 import "core:strings"
-// for later
-import js "core:encoding/json" // maybe
 import _ "core:mem"
 @(require) import "core:os"
 import "core:log"
-
-import "../shapes"
 
 when ODIN_OS == .Windows {
 	greet :: proc() { log.info("fmt.println") } // fmt.println
 }
 fmt :: proc(fmt: string, js: int) -> int { return text.fmt }
 upper :: strings.to_upper
`

@(test)
unused_imports_are_removed_together :: proc(t: ^testing.T) {
	expect_source_action(t, lsp.SOURCE_REMOVE_UNUSED_IMPORTS, REMOVE_ALL, UNUSED)
}

@(test)
all_imports_are_removed_without_leaving_empty_lines :: proc(t: ^testing.T) {
	expect_source_action(t, lsp.SOURCE_REMOVE_UNUSED_IMPORTS, REMOVE_ALL, `
 package game<|>
 
-import "core:fmt"
-import "core:os"
-
 main :: proc() {}
`)
}

@(test)
an_unused_import_can_be_removed_where_it_stands :: proc(t: ^testing.T) {
	expect_quick_fix(t, "Remove unused import \"core:fmt\"", `
 package game
 
-import "core:f<|>mt"
 import "core:os"
 
 main :: proc() {}
`)
	expect_no_code_action(t, "Remove unused import \"core:fmt\"", "package game\n\nimport \"core:fmt\"\nimport \"core:<|>os\"\n")
}

@(test)
imports_that_may_be_used_stay :: proc(t: ^testing.T) {
	for use in ([]string{"x := fmt.println", "using fmt", "fmt.", "f :: fmt", "y := fmt . println", "when false { fmt.println() }"}) {
		source := testkit.join_source("package game<|>\n\nimport \"core:fmt\"\n\nmain :: proc() {\n\t", use, "\n}\n")
		expect_no_code_action(t, REMOVE_ALL, source)
	}
	expect_no_code_action(t, REMOVE_ALL, "package game<|>\n\nimport \"core:fmt\"\n\nmain :: proc() {\n\tx := \"unfinished\n}\n")
	expect_no_code_action(t, REMOVE_ALL, "package game<|>\n\nusing import \"core:fmt\"\n")
	expect_no_code_action(t, REMOVE_ALL, "package game<|>\n\nimport \"core:my-lib\"\n")
}
