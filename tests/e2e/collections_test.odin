package e2e_tests

import "../testkit"
import "core:testing"

@(test)
the_binary_solves_an_unknown_collection_by_adding_the_folder :: proc(t: ^testing.T) {
	client := start_server(t, `
=== main.odin
package game

import gui "kit:ui"

main :: proc() { gui.draw() }
=== menu/menu.odin
package menu

import "kit:ui"

open :: proc() { ui.draw() }
=== libs/kit/ui/ui.odin
package ui

draw :: proc() {}
`)
	defer stop_server(client)
	testkit.open_document(client, "menu/menu.odin", "package menu\n\nimport \"kit:ui\"\n\nopen :: proc() { ui.draw() }\n")
	expect_diagnostics(client, `
=== main.odin
package game

<error: Unknown library collection|import gui "kit:ui"|>

main :: proc() { gui.draw() }
=== menu/menu.odin
package menu

<error: Unknown library collection|import "kit:ui"|>

open :: proc() { ui.draw() }
`)
	expect_symbol_search(client, "ui.draw", {"function ui.draw"})
	expect_command_fix(client, `Add collection "kit": "libs/kit"`, `
=== main.odin
 package game

 import gui "kit:<|>ui"

 main :: proc() { gui.draw() }
=== ravenls.json5
+{
+	"collections": {"kit": "libs/kit"}
+}
`, solves = "Unknown library collection: 'kit'")
	expect_no_diagnostics(client, `
=== main.odin
package game

import gui "kit:ui"

main :: proc() { gui.draw() }
=== menu/menu.odin
package menu

import "kit:ui"

open :: proc() { ui.draw() }
`)
	expect_definition(client, `
=== main.odin
package game

import gui "kit:ui"

main :: proc() { gui.dr<|>aw() }
=== libs/kit/ui/ui.odin
package ui

<def|draw|> :: proc() {}
`)
}

@(test)
the_binary_keeps_the_settings_file_and_solves_an_import_that_is_not_saved :: proc(t: ^testing.T) {
	client := start_server(t, `
=== main.odin
package game
=== ravenls.json5
{
	// ours
	"collections": {
		"engine": "engine" // the renderer
	},
	"check_flags": ["-vet-style"],
}
=== engine/render/render.odin
package render
=== third party/kit/ui/ui.odin
package ui

draw :: proc() {}
`)
	defer stop_server(client)
	expect_symbol_search(client, "ui.draw", {"function ui.draw"})
	type_in_editor(client, `
=== main.odin
 package game
+
+import "kit:ui"
+
+main :: proc() { ui.draw() }
`)
	expect_command_fix(client, `Add collection "kit": "third party/kit"`, `
=== main.odin
 package game

 import "kit:<|>ui"

 main :: proc() { ui.draw() }
=== ravenls.json5
 {
 	// ours
 	"collections": {
-		"engine": "engine" // the renderer
+		"engine": "engine", // the renderer
+		"kit": "third party/kit"
 	},
 	"check_flags": ["-vet-style"],
 }
`)
	expect_no_diagnostics(client, `
=== main.odin
package game

import "kit:ui"

main :: proc() { ui.draw() }
`)
	expect_definition(client, `
=== main.odin
package game

import "kit:ui"

main :: proc() { ui.dr<|>aw() }
=== third party/kit/ui/ui.odin
package ui

<def|draw|> :: proc() {}
`)
}
