package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:fmt"
import "core:slice"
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
		expect_no_completions(client, source, loc = loc)
	} else {
		expect_completions(client, source, includes, excludes, loc = loc)
	}
}

@(test)
an_import_offers_collections_and_packages_of_the_workspace :: proc(t: ^testing.T) {
	excluded := make([dynamic]string, context.temp_allocator)
	append(&excluded, "../notes", ".", "../engine/render", "core:strings", "system:")
	if ODIN_OS != .Windows {
		append(&excluded, "../only_windows")
	}
	expect_paths(t, `import "<|>"`, {"core:", "base:", "vendor:", "engine:", "player", "player/skins", "../shapes"}, excluded[:])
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
paths_are_found_after_other_declarations :: proc(t: ^testing.T) {
	expect_paths(t, "Thing :: struct {\n}\n\nforeign import lib {\n\t\"system:c\",\n\t\"../libs/<|>\",\n}", {"game.a"}, {"notes.txt"})
	expect_paths(t, "Thing :: struct {\n}\n\nLOGO :: #load(\n\t\"../assets/<|>\",\n)", {"icons/", "logo.png"})
	expect_paths(t, "Thing :: struct {\n}\n\nname := \"<|>\"")
}

@(test)
other_text_gets_no_paths :: proc(t: ^testing.T) {
	expect_paths(t, `name := "<|>"`)
	expect_paths(t, `// import "<|>"`)
	expect_paths(t, "help := `\nimport \"<|>\"\n`")
	expect_paths(t, `HASH :: #hash("<|>", "crc32")`)
	expect_paths(t, "import \"player\nLOGO :: #load(`assets\n/<|>`)")
	expect_paths(t, "LOGO :: #load(`<|>\n`)")
	expect_paths(t, "LOGO :: #load(\"assets\\<|>\")")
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

@(test)
folders_of_the_disk_are_offered_as_they_can_be_written :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("\n=== a/one.txt\n=== b -> a\n=== two.txt -> a/one.txt\n=== three.txt\n")
	names := []string{"say \"hi\".txt", "back\\slash.txt", "tick`.txt", "tab\t.txt", "sp ace é.txt"}
	excluded := []string{"two.txt/", "say \"hi\".txt", "back\\slash.txt", "tick`.txt", "tab\t.txt"}
	when ODIN_OS == .Windows {
		names = {"tick`.txt", "sp ace é.txt"}
		excluded = {"two.txt/", "tick`.txt"}
	}
	for name in names {
		files = slice.concatenate([][]testkit.Project_File{files, {{path = name}}})
	}
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	client := testkit.connect_in_process(t, nil, testkit.default_options(), directory)
	defer testkit.disconnect(client)
	testkit.initialize(client, testkit.default_options())
	expect_completions(client, "=== main.odin\npackage game\n\nTEXT :: #load(\"<|>\")\n", {"a/", "b/", "two.txt", "three.txt", "sp ace é.txt"}, excluded)
	expect_completions(client, "=== more.odin\npackage game\n\nTEXT :: #load(\"b/<|>\")\n", {"one.txt"}, nil)
}

@(test)
the_editor_asks_again_while_names_of_libraries_are_typed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start_indexed_server(t, PROJECT, SETTINGS)
	defer testkit.disconnect(client)
	cases := []struct {code: string, is_incomplete: bool}{{`import "`, true}, {`import "pl`, true}, {`import "core:`, false}, {`X :: #load("`, false}}
	for c, i in cases {
		path := fmt.tprintf("asked_%d.odin", i)
		testkit.open_document(client, path, testkit.join_source("package main\n", c.code))
		params := lsp.Completion_Params{text_document = {testkit.uri_in(client, path)}, position = {1, u32(len(c.code))}}
		list, _ := testkit.request_result(client, "textDocument/completion", params, lsp.Completion_List)
		testing.expectf(t, len(list.items) > 0 && list.is_incomplete == c.is_incomplete, "%s: %d items, incomplete: %v", c.code, len(list.items), list.is_incomplete)
	}
}

@(test)
paths_that_start_with_the_typed_text_come_first :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start_indexed_server(t, "=== a/sun/s.odin\npackage sun\n=== suns_and_moons/s.odin\npackage suns\n=== suns/s.odin\npackage suns\n")
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package main\n\nimport \"su\"\n")
	params := lsp.Completion_Params{text_document = {testkit.uri_in(client, "main.odin")}, position = {2, u32(len("import \"su"))}}
	list, _ := testkit.request_result(client, "textDocument/completion", params, lsp.Completion_List)
	slice.sort_by(list.items, proc(a, b: lsp.Completion_Item) -> bool {
		return a.sort_text < b.sort_text
	})
	labels := slice.mapper(list.items, proc(item: lsp.Completion_Item) -> string {
		return item.label
	})
	testing.expectf(t, slice.equal(labels, []string{"suns", "suns_and_moons", "a/sun"}), "%v", labels)
}
