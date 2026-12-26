package unit_tests

import "../../src/lsp"
import "../../src/text"
import "../testkit"
import "core:fmt"
import "core:slice"
import "core:strings"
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
organizing_keeps_a_heading_above_its_imports :: proc(t: ^testing.T) {
	expect_source_action(t, lsp.SOURCE_ORGANIZE_IMPORTS, ORGANIZE, `
 package game<|>
 
 // Standard library
-import "core:os"
 import "core:fmt"
+import "core:os"
 
 // Ours
-import "../shapes"
 import "../art"
+import "../shapes"
`)
	expect_source_action(t, lsp.SOURCE_ORGANIZE_IMPORTS, ORGANIZE, `
 package game<|>
 
-import "core:time"
 import "core:mem"
+import "core:time"
 
 /* Everything
    else */
-import "vendor:raylib"
 import "core:fmt"
+import "vendor:raylib"
 
-import "core:strings"
 import "core:bytes"
+import "core:strings"
`)
}

@(test)
organizing_moves_a_comment_that_belongs_to_one_import :: proc(t: ^testing.T) {
	expect_source_action(t, lsp.SOURCE_ORGANIZE_IMPORTS, ORGANIZE, `
 package game<|>
 
-// draws
-import "vendor:raylib"
-
 import "core:fmt"
+
+// draws
+import "vendor:raylib"
`)
}

@(test)
organizing_leaves_disabled_imports_where_they_are :: proc(t: ^testing.T) {
	expect_source_action(t, lsp.SOURCE_ORGANIZE_IMPORTS, ORGANIZE, `
 package game<|>
 
-import "core:mem"
 import "base:intrinsics"
+import "core:mem"
 // import "base:sanitizer"
-import "core:fmt"
 import "base:runtime"
+import "core:fmt"
`)
}

@(test)
organizing_does_not_touch_what_it_cannot_move_safely :: proc(t: ^testing.T) {
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nimport \"core:fmt\"\nimport \"core:strings\"\n\nimport \"../shapes\"\n")
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nimport \"core:strings\"; import \"core:fmt\"\n")
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nimport \"core:strings\"\nimport \"core:\n")
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nmain :: proc() {}\n")
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nLIMIT :: 1; import \"core:strings\"\nimport \"core:fmt\"\n")
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nimport \"core:strings\"\nimport \"core:fmt\"; LIMIT :: 1\n")
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nimport \"core:strings\"\n) half\nimport \"core:fmt\"\n")
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\n@(require\nimport \"core:strings\"\nimport \"core:fmt\"\n")
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nusing import \"core:strings\"\nimport \"core:fmt\"\n")
	expect_no_code_action(t, ORGANIZE, "package game<|>\n\nimport \"core:strings\"\nimport core\nimport \"core:fmt\"\n")
}

@(test)
organizing_works_while_the_code_below_is_broken :: proc(t: ^testing.T) {
	expect_source_action(t, lsp.SOURCE_ORGANIZE_IMPORTS, ORGANIZE, `
 package game<|>
 
-import "core:strings"
 import "core:fmt"
+import "core:strings"
 
 main :: proc() {
 	greet(
`)
}

@(test)
organizing_keeps_duplicates_that_say_more :: proc(t: ^testing.T) {
	expect_source_action(t, lsp.SOURCE_ORGANIZE_IMPORTS, ORGANIZE, `
 package game<|>
 
 import "core:fmt"
 import "core:fmt" // for later
 import "core:fmt" /* or never */
 @(require) import "core:fmt"
 import text "core:fmt"
-import "core:fmt"
`)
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
 // for later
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
a_heading_stays_while_an_import_follows_it :: proc(t: ^testing.T) {
	expect_source_action(t, lsp.SOURCE_REMOVE_UNUSED_IMPORTS, REMOVE_ALL, `
 package game<|>
 
 // ---- networking ----
-import "core:net"
-import "core:mem"
 import "core:strings"
 
 upper :: strings.to_upper
`)
	expect_source_action(t, lsp.SOURCE_REMOVE_UNUSED_IMPORTS, REMOVE_ALL, `
 package game<|>
 
-// ---- networking ----
-import "core:net"
-import "core:mem"
-
 // ---- text ----
 import "core:strings"
 
 upper :: strings.to_upper
`)
	expect_quick_fix(t, `Remove unused import "core:net"`, `
 package game
 
 // ---- networking ----
-import "core:ne<|>t"
 import "core:mem"
`)
	expect_quick_fix(t, `Remove unused import "core:net"`, `
 package game
 
-// sockets
-import "core:ne<|>t"
 // allocators
 import "core:mem"
`)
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

@(private = "file")
start_with_packages :: proc(t: ^testing.T) -> ^testkit.Client {
	return start_indexed_server(t, `
=== start.odin
package start
=== shapes/shapes.odin
package shapes

area :: proc() {}
=== other/strings/strings.odin
package strings

shout :: proc() {}
=== my-lib/lib.odin
package lib

run :: proc() {}
=== engine/render/render.odin
package render

draw :: proc() {}
=== only_windows/only_windows.odin
#+build windows
package only_windows
`, `"collections": {"engine": "engine"}`)
}

@(test)
a_missing_import_is_added_after_the_package :: proc(t: ^testing.T) {
	client := start_with_packages(t)
	defer testkit.disconnect(client)
	expect_quick_fix(client, "Import \"core:strings\"", `
=== game/a.odin
 package game
 
+import "core:strings"
+
 shout :: proc(name: string) -> string {
 	return str<|>ings.to_upper(name)
 }
`)
	expect_quick_fix(client, "Import \"../shapes\"", `
=== game/b.odin
 package game // the game
+
+import "../shapes"
+
 main :: proc() { shapes.<|>area() }
`)
	expect_quick_fix(client, "Import \"engine:render\"", `
=== game/c.odin
 package game
 
+import "engine:render"
+
 main :: proc() { x: render.Sha<|>der }
`)
	expect_quick_fix(client, "Import \"../my-lib\"", `
=== game/d.odin
 package game
 
+import lib "../my-lib"
+
 main :: proc() { li<|>b.run() }
`)
}

@(test)
a_missing_import_joins_the_others_in_order :: proc(t: ^testing.T) {
	client := start_with_packages(t)
	defer testkit.disconnect(client)
	expect_quick_fix(client, "Import \"core:strings\"", `
=== game/a.odin
 package game
 
 import "base:runtime"
 import "core:fmt" // prints
+import "core:strings"
 import "core:time"
 
 import "vendor:raylib"
 
 shout :: proc() { str<|>ings.to_upper() }
`)
	expect_quick_fix(client, "Import \"core:fmt\"", `
=== game/b.odin
 package game
 
+import "core:fmt"
 // draws
 import "vendor:raylib"
 
 shout :: proc() { f<|>mt.println() }
`)
	expect_quick_fix(client, "Import \"../shapes\"", `
=== game/c.odin
 package game
 
 import "core:fmt"
+import "../shapes"
 
 shout :: proc() { shapes<|>.area() }
`)
}

@(test)
the_package_that_declares_the_name_is_offered_first :: proc(t: ^testing.T) {
	client := start_with_packages(t)
	defer testkit.disconnect(client)
	expect_import_offers(client, "game/a.odin", "strings.to_upper", {"core:strings", "../other/strings"})
	expect_import_offers(client, "game/b.odin", "strings.shout", {"../other/strings", "core:strings"})
	expect_import_offers(client, "game/c.odin", "strings.nothing", {"../other/strings", "core:strings"})
	expect_import_offers(client, "game/d.odin", "json.Value", {"core:encoding/json"})
	expect_import_offers(client, "game/e.odin", "only_windows.x", []string{"../only_windows"} if ODIN_OS == .Windows else nil)
	expect_import_offers(client, "game/f.odin", "nowhere.x", {})
	expect_import_offers(client, "game/g.odin", "game.x", {})
}

@(private = "file")
expect_import_offers :: proc(client: ^testkit.Client, path, use: string, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	code := testkit.join_source("package game\n\nmain :: proc() { ", use, " }\n")
	testkit.open_document(client, path, code)
	cursor := u32(len("main :: proc() { "))
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, path)},
		range         = {{2, cursor}, {2, cursor}},
	}
	params.ctx.only = {lsp.QUICK_FIX}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action, loc)
	offered := make([]string, len(actions))
	for action, i in actions {
		offered[i] = strings.trim_suffix(strings.trim_prefix(action.title, "Import \""), "\"")
	}
	testing.expectf(client.t, slice.equal(offered, expected), "%s offers %q instead of %q", use, offered, expected, loc = loc)
}

@(test)
an_import_cut_off_at_the_end_of_the_file_is_no_problem :: proc(t: ^testing.T) {
	for ending in ([]string{"import", "import ", "import\n", "import f", "import f ", "import \"", "import \"core:fmt", "@(require) import", "import \"a\" import", "using import", "import `", "import 'a", "import é"}) {
		expect_no_code_action(t, ORGANIZE, testkit.join_source("package game<|>\n\n", ending))
	}
}

@(test)
a_local_name_of_another_procedure_does_not_hide_a_missing_import :: proc(t: ^testing.T) {
	client := start_with_packages(t)
	defer testkit.disconnect(client)
	expect_quick_fix(client, "Import \"core:strings\"", `
=== game/a.odin
 package game
 
+import "core:strings"
+
 other :: proc(strings: int) {}
 main :: proc() { str<|>ings.to_upper() }
`)
	expect_quick_fix(client, "Import \"core:strings\"", `
=== game/b.odin
 package game
 
+import "core:strings"
+
 main :: proc() {
 	{
 		strings := 1
 	}
 	str<|>ings.to_upper()
 }
`)
}

@(test)
windows_line_endings_are_kept_by_import_actions :: proc(t: ^testing.T) {
	code :: "package game\r\n\r\nimport \"core:os\"\r\nimport \"vendor:raylib\"\r\nimport \"core:fmt\"\r\n"
	client := start_with_packages(t)
	defer testkit.disconnect(client)
	testkit.open_document(client, "game/a.odin", code)
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, "game/a.odin")},
	}
	params.ctx.only = {lsp.SOURCE_ORGANIZE_IMPORTS}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	if !testing.expect_value(t, len(actions), 1) {
		return
	}
	edits := actions[0].edit.(lsp.Workspace_Edit).changes[params.text_document.uri]
	organized, _ := text.apply_edits(code, edits, client.encoding, context.temp_allocator)
	testing.expect_value(t, organized, "package game\r\n\r\nimport \"core:fmt\"\r\nimport \"core:os\"\r\n\r\nimport \"vendor:raylib\"\r\n")
}

@(test)
names_that_are_declared_need_no_import :: proc(t: ^testing.T) {
	client := start_with_packages(t)
	defer testkit.disconnect(client)
	uses := []string {
		"import \"core:strings\"\nmain :: proc() { str<|>ings.to_upper() }",
		"import strings \"core:fmt\"\nmain :: proc() { str<|>ings.to_upper() }",
		"main :: proc(strings: Text) { str<|>ings.to_upper() }",
		"main :: proc() { strings, ok := texts(); str<|>ings.to_upper() }",
		"main :: proc() { for strings in texts { str<|>ings.to_upper() } }",
		"main :: proc() { for text, strings in texts { str<|>ings.to_upper() } }",
		"main :: proc() { switch strings in text { case Text: str<|>ings.to_upper() } }",
		"main :: proc() { if strings := text; true { str<|>ings.to_upper() } }",
		"strings: Text\nmain :: proc() { str<|>ings.to_upper() }",
		"foreign import strings \"system:c\"\nmain :: proc() { str<|>ings.to_upper() }",
		"main :: proc() { text.str<|>ings.to_upper() }",
		"main :: proc() { name := str<|>ings }",
		"when ODIN_DEBUG { strings :: Text } else { strings :: Text }\nText :: struct {}\nx :: str<|>ings.to_upper",
		"foreign import lib \"system:c\"\nforeign lib { strings: Text }\nText :: struct {}\nmain :: proc() { str<|>ings.to_upper() }",
		"Game :: struct { strings: Text }\nText :: struct {}\nmain :: proc(using game: Game) { str<|>ings.to_upper() }",
	}
	for use, i in uses {
		path := fmt.tprintf("game_%d/main.odin", i)
		expect_no_code_action(client, "Import \"core:strings\"", testkit.join_source("\n=== ", path, "\npackage game\n\n", use, "\n"))
	}
	testkit.open_document(client, "team/names.odin", "package team\n\nstrings: Text\n")
	expect_symbol_search(client, "team.strings", {"variable team.strings"})
	testkit.open_document(client, "crew/names.odin", "package crew\n\n@(private = \"file\")\nstrings: Text\n")
	expect_symbol_search(client, "crew.strings", {"variable crew.strings"})
	expect_quick_fix(client, "Import \"core:strings\"", `
=== crew/main.odin
 package crew
 
+import "core:strings"
+
 x := str<|>ings.to_upper
`)
	expect_no_code_action(client, "Import \"core:strings\"", "\n=== team/main.odin\npackage team\n\nmain :: proc() { str<|>ings.to_upper() }\n")
}

@(test)
a_closed_file_knows_its_local_names :: proc(t: ^testing.T) {
	client := start_with_packages(t)
	defer testkit.disconnect(client)
	expect_no_code_action(client, "Import \"core:strings\"", "\n=== game/a.odin\npackage game\n\nmain :: proc() {\n\tstrings := texts()\n\tstr<|>ings.to_upper()\n}\n", is_open = false)
	expect_quick_fix(client, "Import \"core:strings\"", `
=== game/b.odin
 package game
 
+import "core:strings"
+
 main :: proc() { str<|>ings.to_upper() }
`, is_open = false)
}

@(test)
a_package_that_imports_this_one_is_not_offered :: proc(t: ^testing.T) {
	client := start_indexed_server(t, `
=== start.odin
package start
=== tools/tools.odin
package tools
=== tools/more.odin
package tools

import "../game"
=== shapes/shapes.odin
package shapes

import "../art"
`)
	defer testkit.disconnect(client)
	expect_no_code_action(client, `Import "../tools"`, "=== game/c.odin\npackage game\n\nx := <|>tools.y\n")
	expect_quick_fix(client, `Import "../shapes"`, `
=== game/b.odin
 package game
 
+import "../shapes"
+
 x := <|>shapes.y
`)
}

@(test)
packages_that_reach_this_one_are_not_offered_as_imports :: proc(t: ^testing.T) {
	client := start_indexed_server(t, `
=== mid/mid.odin
package mid

import "../game"
=== far/far.odin
package far

import "../mid"
=== game/parts/parts.odin
package parts

import up ".."
=== tools/tools.odin
package tools

import engine "eng:."
`, `"collections": {"eng": "game"}`)
	defer testkit.disconnect(client)
	expect_no_code_action(client, `Import "../far"`, "=== game/a.odin\npackage game\n\nx := <|>far.y\n")
	expect_no_code_action(client, `Import "parts"`, "=== game/b.odin\npackage game\n\nx := <|>parts.y\n")
	expect_no_code_action(client, `Import "../tools"`, "=== game/c.odin\npackage game\n\nx := <|>tools.y\n")
}

@(test)
quick_fixes_name_the_compiler_errors_that_they_solve :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start_with_packages(t)
	defer testkit.disconnect(client)
	code :: "package game\n\nimport str \"core:strings\"\n\nmain :: proc() { fmt.println(1) }\n"
	unused := lsp.Diagnostic{range = {{2, 7}, {2, 10}}, message = "'str' declared but not used"}
	missing := lsp.Diagnostic{range = {{4, 17}, {4, 20}}, message = "Undeclared name: fmt"}
	others := []lsp.Diagnostic {
		{range = unused.range, message = "'string' declared but not used"},
		{range = missing.range, message = "Undeclared name: fm"},
		{range = {{0, 0}, {0, 3}}, message = missing.message},
	}
	testkit.open_document(client, "game/a.odin", code)
	expect_solved(client, unused, others, `Remove unused import "core:strings"`)
	expect_solved(client, missing, others, `Import "core:fmt"`)
}

@(private = "file")
expect_solved :: proc(client: ^testkit.Client, solved: lsp.Diagnostic, others: []lsp.Diagnostic, title: string, loc := #caller_location) {
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, "game/a.odin")},
		range         = solved.range,
	}
	params.ctx.diagnostics = slice.concatenate([][]lsp.Diagnostic{others, {solved}})
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action, loc)
	for action in actions {
		if action.title != title {
			continue
		}
		testing.expect(client.t, action.is_preferred, loc = loc)
		if testing.expect_value(client.t, len(action.diagnostics), 1, loc = loc) {
			testing.expect_value(client.t, action.diagnostics[0].message, solved.message, loc = loc)
		}
		return
	}
	testing.expectf(client.t, false, "%q is not offered", title, loc = loc)
}
