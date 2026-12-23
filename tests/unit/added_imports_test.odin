package unit_tests

import "../../src/arenas"
import "../../src/lsp"
import "../../src/syntax"
import "../../src/text"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
expect_added_strings :: proc(t: ^testing.T, diff: string, loc := #caller_location) {
	client := start_indexed_server(t, "package start\n", loc = loc)
	defer testkit.disconnect(client)
	expect_quick_fix(client, `Import "core:strings"`, testkit.join_source("\n=== game/a.odin", diff), loc = loc)
}

@(test)
an_added_import_stays_out_of_a_comment_that_goes_on :: proc(t: ^testing.T) {
	expect_added_strings(t, `
 package game
 
-import "core:fmt" /* printing
+import "core:fmt"
+import "core:strings" /* printing
    and more */
 
 x := str<|>ings.to_upper
`)
}

@(test)
an_added_import_stays_out_of_nested_comments :: proc(t: ^testing.T) {
	expect_added_strings(t, `
 package game
 
-import "core:fmt" /* printing /* all */
+import "core:fmt"
+import "core:strings" /* printing /* all */
    and more */
 
 x := str<|>ings.to_upper
`)
}

@(test)
an_added_import_stays_out_of_a_raw_string :: proc(t: ^testing.T) {
	expect_added_strings(t, testkit.join_source(`
 package game
 
-import "core:fmt"; HELP :: `, "`usage:", `
+import "core:fmt"
+import "core:strings"; HELP :: `, "`usage:", `
   game`, "`", `
 
 x := str<|>ings.to_upper
`))
}

@(test)
an_added_import_stays_out_of_a_procedure :: proc(t: ^testing.T) {
	expect_added_strings(t, `
 package game
 
-import "core:fmt"; upper :: proc() {
+import "core:fmt"
+import "core:strings"; upper :: proc() {
 	str<|>ings.to_upper()
 }
`)
}

@(test)
an_added_import_stays_below_a_package_clause_in_the_same_line :: proc(t: ^testing.T) {
	expect_added_strings(t, `
-package game; import "core:time"
+package game; import "core:time"
+import "core:strings"
 
 x := str<|>ings.to_upper
`)
}

@(test)
an_added_import_stays_between_the_package_clause_and_code_in_the_same_line :: proc(t: ^testing.T) {
	expect_added_strings(t, `
-package game; upper :: proc() {
+package game
+
+import "core:strings"; upper :: proc() {
 	str<|>ings.to_upper()
 }
`)
}

@(test)
an_added_import_stays_out_of_a_comment_behind_the_package_clause :: proc(t: ^testing.T) {
	expect_added_strings(t, `
-package game /* the
+package game
+
+import "core:strings" /* the
    game */
 
 x := str<|>ings.to_upper
`)
}

@(test)
an_added_import_stays_below_a_package_clause_behind_a_comment :: proc(t: ^testing.T) {
	expect_added_strings(t, `
 /* the
    game */ package game
+import "core:strings"
 import "vendor:raylib"
 
 x := str<|>ings.to_upper
`)
}

@(test)
an_added_import_goes_below_the_heading_of_its_block :: proc(t: ^testing.T) {
	expect_added_strings(t, `
 package game
 
 // Standard library
+import "core:strings"
 import "core:time"
 import "core:unicode"
 
 x := str<|>ings.to_upper
`)
	expect_added_strings(t, `
 package game
 
+import "core:strings"
 // clocks
 import "core:time"
 
 x := str<|>ings.to_upper
`)
}

@(test)
an_added_import_ignores_an_unfinished_one :: proc(t: ^testing.T) {
	expect_added_strings(t, `
 package game
 
 import "core:fmt"
+import "core:strings"
 import "core:zi
 
 x := str<|>ings.to_upper
`)
}

@(test)
an_added_import_is_an_import_in_every_layout :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "package start\n")
	defer testkit.disconnect(client)
	files: arenas.Pool
	arenas.init(&files, syntax.ARENA_LIMITS)
	defer arenas.destroy(&files)

	headers := []string{"package game", "/* a\n */ package game", "package game;", "package game // a", "package game /* a\n */", "package game /* /* a */\n */", "package game; HELP :: `a\n`", "package game; upper :: proc() {\n}", "#+build !js\npackage game"}
	separators := []string{"\n", "\n\n", ";", "\n// a\n", "\n/* a\n*/ ", "\r\n"}
	firsts := []string{"", `import "core:fmt"`, `import "vendor:raylib"`, "@(require)\nimport \"core:fmt\"", "import \"core:fmt\" /* a */ /* b\n*/", "import \"core:fmt\"; NAME :: `\n`", "import \"core:fmt\"; Z :: struct {\n}"}
	seconds := []string{"", `import "core:time"`, `import "core:time"; Y :: 1`, `import "core:`, "import"}
	path :: "game/a.odin"
	testkit.open_document(client, path, "")
	for header in headers {
		for first in firsts {
			for second in seconds {
				for separator in separators {
					context.allocator = context.temp_allocator
					code := strings.concatenate({header, separator, first, separator, second, "\nx := strings.to_upper\n"})
									testkit.change_document(client, path, code)
					lines := text.line_starts(code)
					cursor := text.position_at(code, lines, strings.last_index(code, "strings"), client.encoding)
					params := lsp.Code_Action_Params{text_document = {testkit.uri_in(client, path)}, range = {cursor, cursor}}
					params.ctx.only = {lsp.QUICK_FIX}
					actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
					before := syntax.create(&files, "/a.odin", 0, code)
					defer syntax.release(before)
					if len(actions) == 0 {
						testing.expectf(t, len(syntax.errors(before)) > 0, "nothing is offered for:\n%s", code)
						continue
					}
					edits := actions[0].edit.(lsp.Workspace_Edit).changes[params.text_document.uri]
					changed, _ := text.apply_edits(code, edits, client.encoding)
					file := syntax.create(&files, "/a.odin", 0, changed)
					defer syntax.release(file)
					count := 0
					for candidate in syntax.list_imports(file) {
						count += 1 if candidate.path == "core:strings" else 0
					}
					is_fine := count == 1 && len(syntax.errors(file)) == len(syntax.errors(before)) && len(syntax.tree(file).decls) == len(syntax.tree(before).decls) + 1
					testing.expectf(t, is_fine, "the import is lost in:\n%s\n--- before\n%s", changed, code)
				}
			}
		}
	}
}

@(test)
only_an_import_with_lines_of_its_own_can_move :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files: arenas.Pool
	arenas.init(&files, syntax.ARENA_LIMITS)
	defer arenas.destroy(&files)
	cases := []struct {code: string, is_movable: bool}{
		{`import "core:fmt"`, true},
		{"import text `core:fmt`; // note", true},
		{`import core`, false},
		{`using import "core:fmt"`, false},
		{`X :: 1; import "core:fmt"`, false},
		{`import "core:fmt"; X :: 1`, false},
	}
	for c in cases {
		file := syntax.create(&files, "/a.odin", 0, testkit.join_source("package game\n\n", c.code, "\n"))
		defer syntax.release(file)
		imports := syntax.list_imports(file)
		testing.expectf(t, len(imports) == 1 && imports[0].is_movable == c.is_movable, "%s: %v", c.code, imports)
	}
}
