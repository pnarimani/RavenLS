#+build darwin, linux
package unit_tests

import "../testkit"
import "core:os"
import "core:testing"

@(private = "file")
LINKED_PACKAGE :: `
=== real/dep/real.odin
package dep
=== real/pkg/other.odin
package pkg
=== real/a.txt
=== via/dep/via.odin
package dep
=== via/a.txt
=== via/b.txt
=== via/pkg -> ../real/pkg
`

@(test)
paths_start_at_the_folder_as_the_editor_spells_it :: proc(t: ^testing.T) {
	expect_links(t, LINKED_PACKAGE + `
=== via/pkg/main.odin
package pkg<|>

import "<link: via/dep/via.odin|../dep|>"
TEXT :: #load("<link: via/a.txt|../a.txt|>")
`)
	client := start_indexed_server(t, LINKED_PACKAGE)
	defer testkit.disconnect(client)
	expect_completions(client, "=== via/pkg/files.odin\npackage pkg\n\nTEXT :: #load(\"../<|>\")\n", {"b.txt"}, nil)
	expect_completions(client, "=== via/pkg/packages.odin\npackage pkg\n\nimport \"<|>\"\n", {"../dep"}, {"../../via/dep"})
	expect_quick_fix(client, `Import "../dep"`, `
=== via/pkg/missing.odin
 package pkg
 
+import "../dep"
+
 x := <|>dep.y
`)
}

@(test)
a_folder_that_is_linked_from_elsewhere_has_the_name_of_the_link :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("\n=== lib/lib.odin\npackage lib\n\nrun :: proc() {}\n")
	outside := testkit.create_directory(files)
	defer testkit.remove_directory(outside)
	client := start_indexed_server(t, testkit.join_source("\n=== game/start.odin\npackage game\n=== thing -> ", outside, "/lib\n"))
	defer testkit.disconnect(client)
	expect_completions(client, "=== game/a.odin\npackage game\n\nimport \"<|>\"\n", {"../thing"}, nil)
	expect_quick_fix(client, `Import "../thing"`, `
=== game/b.odin
 package game
 
+import "../thing"
+
 x := <|>thing.run
`)
	expect_no_code_action(client, `Import "../thing"`, "=== game/c.odin\npackage game\n\nx := <|>lib.run\n")
	testkit.change_on_disk(client, "thing/lib.odin", "package lib\n\nrun :: proc() {}\nstop :: proc() {}\n")
	expect_symbol_search(client, "thing.stop", {"function lib.stop"})
	expect_quick_fix(client, `Import "../thing"`, `
=== game/d.odin
 package game
 
+import "../thing"
+
 x := <|>thing.stop
`)
	testkit.change_on_disk(client, "thing/more.odin", "package lib\n\npause :: proc() {}\n")
	expect_symbol_search(client, "lib.pause", {"function lib.pause"})
	expect_quick_fix(client, `Import "../thing"`, `
=== game/e.odin
 package game
 
+import "../thing"
+
 x := <|>thing.pause
`)
	real_path := testkit.join_source("../../", os.base(outside), "/lib")
	expect_completions(client, "=== game/f.odin\npackage game\n\nimport \"<|>\"\n", {"../thing"}, {real_path})
}

@(test)
a_link_inside_of_the_workspace_does_not_rename_its_target :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "\n=== game/start.odin\npackage game\n=== lib/lib.odin\npackage lib\n=== alias -> lib\n=== other -> lib\n")
	defer testkit.disconnect(client)
	expect_completions(client, "=== game/a.odin\npackage game\n\nimport \"<|>\"\n", {"../lib"}, {"../alias", "../other"})
}
