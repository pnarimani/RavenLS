package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
expect_offered :: proc(t: ^testing.T, source: string, includes: []string, excludes: []string = nil, settings := "", loc := #caller_location) {
	client := testkit.start_indexed_server(t, source, settings, loc = loc)
	defer testkit.stop_server(client, loc)
	expect_completions(client, source, includes, excludes, loc = loc)
}

@(private = "file")
expect_import :: proc(t: ^testing.T, accept, diff: string, support := lsp.Completion_Item_Support{}, loc := #caller_location) {
	context.allocator = context.temp_allocator
	change, problem := testkit.parse_diff(diff)
	testing.expect_value(t, problem, "", loc = loc)
	client := testkit.start_indexed_server(t, testkit.render_project(change.before), support = support, loc = loc)
	defer testkit.stop_server(client, loc)
	expect_completion_edit(client, accept, diff, loc)
}

@(test)
names_of_other_packages_come_with_their_import :: proc(t: ^testing.T) {
	expect_import(t, "strings.to_upper", `
 package game
 
+import "core:strings"
+
 main :: proc() {
-	x := to_up<|>
+	x := strings.to_upper
 }
`)
	expect_import(t, "strings.to_upper", `
 package game
 
 import "core:fmt"
+import "core:strings"
 
 main :: proc() {
-	x := to_up<|>
+	x := strings.to_upper
 }
`)
	expect_import(t, "render.draw", `
=== main.odin
 package game
 
+import "render"
+
 main :: proc() {
-	dra<|>
+	render.draw
 }
=== render/render.odin
 package render
 
 draw :: proc() {}
`)
	expect_import(t, "render.draw", `
=== game/main.odin
 package game
 
+import "../render"
+
 main :: proc() {
-	dra<|>
+	render.draw
 }
=== render/render.odin
 package render
 
 draw :: proc() {}
`)
}

@(test)
packages_that_are_imported_are_used_by_their_name :: proc(t: ^testing.T) {
	expect_import(t, "strings.to_upper", `
 package game
 
 import "core:strings"
 
 main :: proc() {
-	to_up<|>
+	strings.to_upper
 }
`)
	expect_import(t, "str.to_upper", `
 package game
 
 import str "core:strings"
 
 main :: proc() {
-	to_up<|>
+	str.to_upper
 }
`)
}

@(test)
a_completed_import_gets_another_name_if_its_own_is_taken :: proc(t: ^testing.T) {
	expect_import(t, "core_strings.to_upper", `
 package game
 
+import core_strings "core:strings"
+
 main :: proc(strings: []string) {
-	to_up<|>
+	core_strings.to_upper
 }
`)
	expect_import(t, "encoding_json.Value", `
=== main.odin
 package game
 
+import encoding_json "core:encoding/json"
 import "json"
 
 main :: proc() {
-	x: Valu<|>
+	x: encoding_json.Value
 }
=== json/json.odin
 package json
 
 parse :: proc() {}
`)
	expect_import(t, "draw.line", `
=== main.odin
 package game
 
+import draw "2d"
+
 main :: proc() {
-	lin<|>
+	draw.line
 }
=== 2d/draw.odin
 package draw
 
 line :: proc() {}
`)
}

@(private = "file")
LIBRARIES :: `
=== render/render.odin
package render

drop_frame :: proc() {}
@(private)
drop_secret :: proc() {}
@(private = "file")
drop_local :: proc() {}
@(test)
drop_test :: proc(t: rawptr) {}
@(builtin)
drop_builtin :: proc() {}
Drop :: struct {}
=== render/windows.odin
#+build ` + OTHER_BUILD_TAG + `
package render

drop_window :: proc() {}
=== only_windows/a.odin
#+build ` + OTHER_BUILD_TAG + `
package only_windows

drop_everything :: proc() {}
=== other.odin
package game

drop_item :: proc() {}
`

@(test)
only_what_can_be_used_is_imported :: proc(t: ^testing.T) {
	inside :: proc(code: string) -> string {
		return testkit.join_source("=== main.odin\npackage game\n\nmain :: proc() {\n\t", code, "\n}", LIBRARIES)
	}
	expect_offered(
		t,
		inside("dro<|>"),
		{"render.drop_frame", "render.Drop", "drop_item"},
		{"render.drop_secret", "render.drop_local", "render.drop_test", "render.drop_builtin", "render.drop_window", "only_windows.drop_everything", "game.drop_item"},
	)
	expect_offered(t, inside("x: dro<|>"), {"render.Drop"}, {"render.drop_frame", "drop_item"})
	expect_offered(t, inside("only_w<|>"), {}, {"only_windows"})
	expect_offered(t, inside("<|>"), {"drop_item"}, {"render.drop_frame", "render"})
	expect_offered(t, inside("x := 1 dro<|>"), {}, {"render.drop_frame"})
	expect_offered(t, inside("break dro<|>"), {}, {"render.drop_frame"})
}

@(private = "file")
IMPORTERS :: `
=== engine/engine.odin
package engine

import "../game"

launch_engine :: proc() {}
=== tools/tools.odin
package tools

import "../engine"

launch_tools :: proc() { engine.launch_engine() }
=== old/old.odin
package old

launch_old :: proc() {}
=== spare/spare.odin
package spare

launch_spare :: proc() {}
`

@(test)
packages_that_import_this_one_are_not_offered :: proc(t: ^testing.T) {
	inside :: proc(code: string) -> string {
		return testkit.join_source("=== game/main.odin\npackage game\n\nmain :: proc() {\n\t", code, "\n}", IMPORTERS)
	}
	expect_offered(t, inside("laun<|>"), {"spare.launch_spare", "old.launch_old"}, {"engine.launch_engine", "tools.launch_tools"})
	expect_offered(t, inside("eng<|>"), {}, {"engine"})
	expect_offered(t, inside("engine.<|>"), {}, {"launch_engine"})
	expect_offered(t, inside("old.<|>"), {"launch_old"})
}

@(test)
folders_that_a_project_leaves_out_are_not_offered :: proc(t: ^testing.T) {
	inside :: proc(code: string) -> string {
		return testkit.join_source("=== game/main.odin\npackage game\n\nmain :: proc() {\n\t", code, "\n}", IMPORTERS)
	}
	settings := `"exclude": ["old"]`
	expect_offered(t, inside("laun<|>"), {"spare.launch_spare"}, {"old.launch_old"}, settings)
	expect_offered(t, inside("old<|>"), {}, {"old"}, settings)
	expect_offered(t, inside("old.<|>"), {}, {"launch_old"}, settings)
}

@(test)
packages_themselves_are_offered :: proc(t: ^testing.T) {
	expect_import(t, "strings", `
 package game
 
+import "core:strings"
+
 main :: proc() {
-	stri<|>
+	strings
 }
`)
	expect_import(t, "json", `
 package game
 
+import "core:encoding/json"
+
 main :: proc() {
-	x: jso<|>
+	x: json
 }
`)
}

@(test)
a_dot_after_a_package_that_is_not_imported_offers_its_names :: proc(t: ^testing.T) {
	expect_import(t, "to_upper", `
 package game
 
+import "core:strings"
+
 main :: proc() {
-	strings.<|>
+	strings.to_upper
 }
`)
	expect_import(t, "Builder", `
 package game
 
+import "core:strings"
+
 main :: proc() {
-	x: strings.Bu<|>
+	x: strings.Builder
 }
`)
	expect_offered(t, "package game\n\nmain :: proc() {\n\tif strings.<|>\n}\n", {"to_upper", "contains"}, {"println"})
	expect_offered(t, "package game\n\nmain :: proc() {\n\tstr.<|>\n}\n", {}, {"to_upper"})
	expect_offered(t, "package game\n\nmain :: proc(strings: []int) {\n\tstrings.<|>\n}\n", {}, {"to_upper"})
}

@(test)
imported_items_tell_where_they_come_from :: proc(t: ^testing.T) {
	source := "package game\n\nmain :: proc() {\n\tto_up<|>\n}\n"
	plain := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(plain)
	expect_completion_item(plain, source, "strings.to_upper", {
		kind   = .Function,
		detail = "proc(s: string, allocator: runtime.Allocator) -> (res: string, err: bool) from core:strings",
	})
	rich := testkit.start_indexed_server(t, source, support = {label_details = true})
	defer testkit.stop_server(rich)
	expect_completion_item(rich, source, "strings.to_upper", {
		kind         = .Function,
		detail       = "proc(s: string, allocator: runtime.Allocator) -> (res: string, err: bool)",
		label_detail = "(s: string, allocator: runtime.Allocator) -> (res: string, err: bool)",
	})
}

@(test)
names_in_scope_come_before_names_to_import :: proc(t: ^testing.T) {
	source := "package game\n\nto_uppercase :: proc() {}\n\nmain :: proc() {\n\tto_up<|>\n}\n"
	client := testkit.start_indexed_server(t, source)
	defer testkit.stop_server(client)
	expect_first_completions(client, source, {"to_uppercase", "strings.to_upper"})
}

@(test)
imported_procedures_become_calls_too :: proc(t: ^testing.T) {
	expect_import(t, "strings.contains", `
 package game
 
+import "core:strings"
+
 main :: proc() {
-	cont<|>
+	strings.contains(${1:s}, ${2:substr})$0
 }
`, {snippets = true})
	expect_import(t, "fmt.println", `
 package game
 
 import "core:fmt"
 
 main :: proc() {
-	printl<|>
+	fmt.println($1)$0
 }
`, {snippets = true})
}

@(private = "file")
CYCLES :: `
=== game/game.odin
package game

x := <|>
=== mid/mid.odin
package mid

import "../game"

mid_thing :: 1
=== far/far.odin
package far

import "../mid"

far_thing :: 1
=== game/parts/parts.odin
package parts

import up ".."

part_thing :: 1
=== tools/tools.odin
package tools

import engine "eng:."

tool_thing :: 1
=== free/free.odin
package free

free_thing :: 1
`

@(test)
packages_that_reach_this_one_are_not_offered :: proc(t: ^testing.T) {
	source, _ := strings.replace(CYCLES, "<|>", "thing<|>", 1, context.temp_allocator)
	expect_offered(t, source, {"free.free_thing"}, {"mid.mid_thing", "far.far_thing", "parts.part_thing", "tools.tool_thing"}, `"collections": {"eng": "game"}`)
}

@(test)
an_import_that_a_local_name_hides_is_not_used :: proc(t: ^testing.T) {
	for code in ([]string{"main :: proc(strings: int) {\n\tto_up<|>\n}\n", "main :: proc() {\n\tstrings := 1\n\tx := to_up<|>\n}\n"}) {
		expect_offered(t, testkit.join_source("package game\n\nimport \"core:strings\"\n\n", code), {"core_strings.to_upper"}, {"strings.to_upper"})
	}
}
