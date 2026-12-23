package unit_tests

import "../testkit"
import "core:testing"

@(private = "file")
PROJECT :: `
=== game/scores.txt
=== game/player/player.odin
package player
=== game/player/skins/skins.odin
package skins
=== shapes/shapes.odin
package shapes
=== only_windows/only_windows.odin
#+build windows
package only_windows
=== notes/readme.txt
=== engine/render/render.odin
package render
=== assets/logo.png
=== assets/icons/a.svg
=== assets/.hidden
=== libs/game.a
=== libs/game.lib
=== libs/notes.txt
=== my-lib/lib.odin
package lib
`

@(private = "file")
SETTINGS :: `"collections": {"engine": "engine", "res": "assets"}`

@(private = "file")
expect_paths :: proc(t: ^testing.T, code: string, includes: []string = nil, excludes: []string = nil, loc := #caller_location) {
	client := start_indexed_server(t, PROJECT, SETTINGS, loc = loc)
	defer testkit.disconnect(client)
	source := testkit.join_source("\n=== game/main.odin\npackage game\n\n", code, "\n")
	if includes == nil && excludes == nil {
		expect_no_completions(client, source, loc)
	} else {
		expect_completions(client, source, includes, excludes, loc)
	}
}

@(test)
an_import_offers_collections_and_packages_of_the_workspace :: proc(t: ^testing.T) {
	expect_paths(t, `import "<|>"`, {"core:", "base:", "vendor:", "engine:", "player", "player/skins", "../shapes"}, {"../only_windows", "../notes", ".", "../engine/render", "core:strings", "system:"})
	expect_paths(t, `import "../<|>"`, {"../shapes", "../engine/render"}, {"core:", "player", "../game", "../game/player"})
	expect_paths(t, `import "pl<|>"`, {"player"}, {"core:", "../shapes"})
	expect_paths(t, `import "./<|>"`, {"player", "player/skins"}, {"../shapes", "core:", "./player"})
	expect_paths(t, `import "./pl<|>"`, {"player"}, {"../shapes"})
	expect_paths(t, `import p "player/<|>"`, {"player/skins"}, {"player", "core:"})
}

@(test)
an_import_offers_the_packages_of_a_collection :: proc(t: ^testing.T) {
	expect_paths(t, `import "core:<|>"`, {"strings", "fmt", "encoding/json"}, {"core:strings", "raylib", "player"})
	expect_paths(t, `import "core:js<|>"`, {"encoding/json"}, {"strings"})
	expect_paths(t, `import "core:encoding/<|>"`, {"encoding/json"}, {"strings"})
	expect_paths(t, `import "engine:<|>`, {"render"}, {"strings"})
	expect_paths(t, `import "nowhere:<|>"`)
}

@(test)
an_import_finds_libraries_by_the_name_of_the_package :: proc(t: ^testing.T) {
	expect_paths(t, `import "str<|>"`, {"core:strings"}, {"core:fmt", "core:"})
	expect_paths(t, `import "js<|>"`, {"core:encoding/json"})
}

@(test)
loaded_files_are_offered_folder_by_folder :: proc(t: ^testing.T) {
	expect_paths(t, `LOGO :: #load("../assets/<|>")`, {"icons/", "logo.png"}, {".hidden", "core:"})
	expect_paths(t, `LOGO :: #load("res:<|>", string)`, {"icons/", "logo.png"}, {"res:"})
	expect_paths(t, `LOGO :: #load("<|>")`, {"player/", "scores.txt", "../", "res:", "engine:", "core:", "base:", "vendor:"}, {"system:"})
	expect_paths(t, `when #exists("../assets/lo<|>") {}`, {"logo.png"}, {"icons/"})
	expect_paths(t, `HASH :: #load_hash("../assets/icons/<|>", "crc32")`, {"a.svg"})
	expect_paths(t, `HASH :: #load_hash("../assets/logo.png", "<|>")`)
	expect_paths(t, `ALL :: #load_directory("../assets/<|>")`, {"icons"}, {"logo.png", "icons/"})
}

@(test)
foreign_imports_offer_libraries_only :: proc(t: ^testing.T) {
	expect_paths(t, `foreign import lib "../libs/<|>"`, {"game.a", "game.lib"}, {"notes.txt"})
	expect_paths(t, `foreign import "<|>"`, {"system:", "engine:", "../", "player/", "core:", "vendor:"}, {"scores.txt"})
	expect_paths(t, "foreign import lib {\n\t\"system:c\",\n\t\"../libs/<|>\",\n}", {"game.a"}, {"notes.txt"})
	expect_paths(t, `foreign import lib "system:<|>"`)
}

@(test)
other_text_gets_no_paths :: proc(t: ^testing.T) {
	expect_paths(t, `name := "<|>"`)
	expect_paths(t, `// import "<|>"`)
	expect_paths(t, "help := `\nimport \"<|>\"\n`")
	expect_paths(t, `HASH :: #hash("<|>", "crc32")`)
	expect_paths(t, `import "core:fmt"<|>`)
	expect_paths(t, `import <|>"core:fmt"`)
}

@(test)
accepting_a_path_replaces_what_was_typed :: proc(t: ^testing.T) {
	client := start_indexed_server(t, PROJECT, SETTINGS)
	defer testkit.disconnect(client)
	cases := []struct {path, before, after, accept: string}{
		{"a.odin", `import "core:enc<|>"`, `import "core:encoding/json"`, "encoding/json"},
		{"b.odin", `import "core:enc<|>oding/xml"`, `import "core:encoding/json"`, "encoding/json"},
		{"c.odin", `import "str<|>"`, `import "core:strings"`, "core:strings"},
		{"d.odin", `import "co<|>`, `import "core:`, "core:"},
		{"e.odin", `import "sha<|>"`, `import "shapes"`, "shapes"},
		{"game/i.odin", `import "../my<|>"`, `import lib "../my-lib"`, "../my-lib"},
		{"j.odin", `import   "my<|>`, `import   lib "my-lib`, "my-lib"},
		{"game/k.odin", `import other "../my<|>"`, `import other "../my-lib"`, "../my-lib"},
		{"l.odin", `import "./sha<|>"`, `import "./shapes"`, "shapes"},
		{"f.odin", `A :: #load("assets/lo<|>go.jpg", string)`, `A :: #load("assets/logo.png", string)`, "logo.png"},
		{"g.odin", `A :: #load("as<|>/logo.png")`, `A :: #load("assets/logo.png")`, "assets/"},
		{"h.odin", `A :: #load("as<|>)`, `A :: #load("assets/)`, "assets/"},
	}
	for c in cases {
		diff := testkit.join_source("\n=== ", c.path, "\n package main\n \n-", c.before, "\n+", c.after, "\n")
		expect_completion_edit(client, c.accept, diff)
	}
}
