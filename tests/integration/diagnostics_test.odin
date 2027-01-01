package integration_tests

import "../../src/lsp"
import "../../src/services/checking"
import "../../src/text"
import "../testkit"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
open_checked :: proc(t: ^testing.T, source: string, encodings := []string{"utf-8", "utf-16"}, loc := #caller_location) -> ^testkit.Client {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(source)
	testing.expect_value(t, problem, "", loc = loc)
	options := testkit.default_options()
	options.services = {checking.SERVICE}
	options.position_encodings = encodings
	return testkit.start_in_process_server(t, files, options, loc)
}

@(test)
checks_follow_the_folders_that_are_open :: proc(t: ^testing.T) {
	client := open_checked(t, `
=== game/main.odin
package game

import "engine:render"

main :: proc() { render.draw() }
=== game/libraries/engine/render/render.odin
package render

draw :: proc() {}
=== game/ravenls.json5
{"collections": {"engine": "libraries/engine"}}
`)
	defer testkit.disconnect(client)
	type_in_editor(client, `
=== game/main.odin
 package game
 
 import "engine:render"
 
-main :: proc() { render.draw() }
+main :: proc() { render.draw(5) }
`)
	expect_diagnostics(client, UNKNOWN_ENGINE)
	testkit.change_folders(client, added = {"game"})
	expect_diagnostics(client, `
=== game/main.odin
package game

import "engine:render"

main :: proc() { <error: Too many arguments|render.draw(5)|> }
`)
	testkit.change_folders(client, removed = {"game"})
	expect_diagnostics(client, UNKNOWN_ENGINE)
}

@(private = "file")
UNKNOWN_ENGINE :: `
=== game/main.odin
package game

<error: Unknown library collection|import "engine:render"|>

main :: proc() { render.draw(5) }
`

@(test)
an_edit_shows_errors_in_packages_that_use_the_code :: proc(t: ^testing.T) {
	client := open_checked(t, `
=== game/player.odin
package game

heal :: proc(amount: int) {}
=== app/main.odin
package app

import "../game"

main :: proc() { game.heal(5) }
=== menu/menu.odin
package menu

import "../app"

open :: proc() { app.main() }
`)
	defer testkit.disconnect(client)
	type_in_editor(client, `
=== game/player.odin
 package game

-heal :: proc(amount: int) {}
+heal :: proc(amount: string) {}
`)
	expect_diagnostics(client, `
=== game/player.odin
package game

heal :: proc(amount: string) {}
=== app/main.odin
package app

import "../game"

main :: proc() { game.heal(<error: Cannot convert|5|>) }
=== menu/menu.odin
package menu

import "../app"

open :: proc() { app.main() }
`)
	type_in_editor(client, `
=== game/player.odin
 package game

-heal :: proc(amount: string) {}
+heal :: proc(amount: int) {}
`)
	expect_no_diagnostics(client, `
=== game/player.odin
package game

heal :: proc(amount: int) {}
=== app/main.odin
package app

import "../game"

main :: proc() { game.heal(5) }
`)
}

@(test)
an_error_survives_an_edit_that_is_undone_at_once :: proc(t: ^testing.T) {
	client := open_checked(t, `
package game

score: int = "one"
`)
	defer testkit.disconnect(client)
	expect_diagnostics(client, `
package game

score: int = <error: Cannot convert|"one"|>
`)
	type_in_editor(client, `
 package game

-score: int = "one"
+score: int = "onex"
`)
	time.sleep(checking.TYPING_PAUSE / 3)
	type_in_editor(client, `
 package game

-score: int = "onex"
+score: int = "one"
`)
	expect_diagnostics(client, `
package game

score: int = <error: Cannot convert|"one"|>
`)
}

@(test)
closing_a_file_brings_back_errors_that_its_edits_removed :: proc(t: ^testing.T) {
	client := open_checked(t, `
=== main.odin
package game

lives := 3
=== player.odin
package game

score: int = "one"
`)
	defer testkit.disconnect(client)
	expected := `
=== main.odin
package game

lives := 3
=== player.odin
package game

score: int = <error: Cannot convert|"one"|>
`
	testkit.open_document(client, "player.odin", "package game\n\nscore: int = \"one\"\n")
	expect_diagnostics(client, expected)
	testkit.change_document(client, "player.odin", "package game\n\nscore: int = \"onex\"\n")
	time.sleep(checking.TYPING_PAUSE / 3)
	testkit.close_document(client, "player.odin")
	for testkit.receive_diagnostics(client, 4 * checking.TYPING_PAUSE) {}
	expect_diagnostics(client, expected)
}

@(test)
warnings_are_shown_as_warnings :: proc(t: ^testing.T) {
	client := open_checked(t, `
package game

@(deprecated = "use heal")
cure :: proc() {}

main :: proc() { cure() }
`)
	defer testkit.disconnect(client)
	expect_diagnostics(client, `
package game

@(deprecated = "use heal")
cure :: proc() {}

main :: proc() { <warning: cure is deprecated: use heal|cure|>() }
`)
	testing.expect(t, slice.equal(client.diagnostics["main.odin"].items[0].tags, []lsp.Diagnostic_Tag{.Deprecated}))
}

@(test)
syntax_errors_keep_the_type_errors_next_to_them :: proc(t: ^testing.T) {
	client := open_checked(t, `
package game

score: int = "one"
`)
	defer testkit.disconnect(client)
	expect_diagnostics(client, `
package game

score: int = <error: Cannot convert|"one"|>
`)
	type_in_editor(client, `
 package game

 score: int = "one"
+lives := )
`)
	expect_diagnostics(client, `
package game

score: int = <error: Cannot convert|"one"|>
lives := <error: |)|>
`)
	type_in_editor(client, `
 package game

 score: int = "one"
-lives := )
+lives := 3
`)
	expect_diagnostics(client, `
package game

score: int = <error: Cannot convert|"one"|>
lives := 3
`)
}

@(test)
the_configuration_decides_what_is_wrong :: proc(t: ^testing.T) {
	client := open_checked(t, `
=== main.odin
package game

import "engine:sound"
import "core:fmt"

VOLUME :: #config(VOLUME, 1)

when VOLUME == 7 && ODIN_OS == .Windows {
	level: int = "loud"
}

main :: proc() { sound.play() }
=== ravenls.json5
{
	"target": "windows_amd64",
	"collections": {"engine": "my engine"},
	"defines": {"VOLUME": 7},
	"check_flags": ["-vet"],
}
=== my engine/sound/sound.odin
package sound

play :: proc() {}
`)
	defer testkit.disconnect(client)
	expect_diagnostics(client, `
package game

import "engine:sound"
import <error: 'fmt' declared but not used|"core:fmt"|>

VOLUME :: #config(VOLUME, 1)

when VOLUME == 7 && ODIN_OS == .Windows {
	level: int = <error: Cannot convert|"loud"|>
}

main :: proc() { sound.play() }
`)
	unused := client.diagnostics["main.odin"].items[0]
	testing.expect(t, slice.equal(unused.tags, []lsp.Diagnostic_Tag{.Unnecessary}))
	testkit.change_on_disk(client, "ravenls.json5", `{"collections": {"engine": "my engine"}}`)
	expect_diagnostics(client, `
package game

import "engine:sound"
import "core:fmt"

VOLUME :: #config(VOLUME, 1)

when VOLUME == 7 && ODIN_OS == .Windows <hint: not compiled for|{
	level: int = "loud"
}|>

main :: proc() { sound.play() }
`)
}

@(test)
libraries_and_tests_need_no_entry_point :: proc(t: ^testing.T) {
	client := open_checked(t, `
=== heal_test.odin
package game

import "core:testing"

@(test)
heal_works :: proc(t: ^testing.T) {}
`)
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, `
=== heal_test.odin
package game

import "core:testing"

@(test)
heal_works :: proc(t: ^testing.T) {}
`)
}

@(test)
files_that_are_not_built_only_show_syntax_errors :: proc(t: ^testing.T) {
	client := open_checked(t, `
=== ignored.odin
#+build ignore
package game

score: int = "one"
lives := )
=== ravenls.json5
{"target": "linux_amd64"}
=== sound_windows.odin
package game

volume: int = "loud"
`)
	defer testkit.disconnect(client)
	testkit.open_document(client, "sound_windows.odin", "package game\n\nvolume: int = \"loud\"\n")
	expect_diagnostics(client, `
=== ignored.odin
<hint: not compiled for|#+build ignore
package game

score: int = "one"
lives := <error: |)|>|>
=== sound_windows.odin
<hint: not compiled for|package game

volume: int = "loud"|>
`)
}

@(test)
greying_follows_the_subtarget_of_the_check_flags :: proc(t: ^testing.T) {
	code := `package game

when ODIN_PLATFORM_SUBTARGET_IOS {
	phone :: 1
} else {
	desk :: 1
}
`
	client := open_checked(t, code)
	defer testkit.disconnect(client)
	expect_diagnostics(client, `package game

when ODIN_PLATFORM_SUBTARGET_IOS <hint: not compiled for|{
	phone :: 1
}|> else {
	desk :: 1
}
`)
	testkit.change_on_disk(client, "ravenls.json5", testkit.odin_root_config(ODIN_ROOT, `"check_flags": ["-subtarget:iphone"]`))
	expect_diagnostics(client, `package game

when ODIN_PLATFORM_SUBTARGET_IOS {
	phone :: 1
} <hint: not compiled for|else {
	desk :: 1
}|>
`)
}

@(test)
programs_that_share_a_folder_do_not_disturb_each_other :: proc(t: ^testing.T) {
	client := open_checked(t, `
=== build.odin
package main

main :: proc() { steps: int = "all" }
=== clean.odin
package main

main :: proc() {}
`)
	defer testkit.disconnect(client)
	expect_diagnostics(client, `
=== build.odin
package main

main :: proc() { steps: int = <error: Cannot convert|"all"|> }
=== clean.odin
package main

main :: proc() {}
`)
}

@(test)
syntax_errors_in_closed_programs_are_shown :: proc(t: ^testing.T) {
	SOURCE :: `
=== game/game.odin
package game

SPEED :: 1
=== tools/one.odin
package main

import "../game"

main :: proc() { _ = game.SPEED }
=== tools/two.odin
package main

import "../game"

main :: proc() { _ = game.SPEED }
`
	BROKEN :: `
=== game/game.odin
package game

SPEED :: 1
=== tools/one.odin
package main

import "../game"

main :: proc() { _ = game.SPEED }
=== tools/two.odin
package main

import "../game"

main :: proc() {
	x := <error: Expected an operand|)|>
}
`
	for opened in ([]string{"", "tools/one.odin"}) {
		client := open_checked(t, SOURCE)
		defer testkit.disconnect(client)
		if opened != "" {
			testkit.open_document(client, opened, "package main\n\nimport \"../game\"\n\nmain :: proc() { _ = game.SPEED }\n")
		}
		testkit.change_on_disk(client, "tools/two.odin", "package main\n\nimport \"../game\"\n\nmain :: proc() {\n\tx := )\n}\n")
		expect_diagnostics(client, BROKEN)
	}
}

@(private = "file")
HEALING :: `
=== main.odin
package game

main :: proc() { heal() }
=== heal.odin
package game

heal :: proc() {}
`

@(private = "file")
expect_message :: proc(client: ^testkit.Client, expected: string, loc := #caller_location) -> (messages: string) {
	context.allocator = context.temp_allocator
	quiet := testkit.DIAGNOSTICS_TIMEOUT
	for {
		shown := make([dynamic]string)
		for _, published in client.diagnostics {
			for item in published.items {
				append(&shown, item.message)
			}
		}
		messages = strings.join(shown[:], "\n")
		if strings.contains(messages, expected) {
			quiet = 4 * checking.TYPING_PAUSE
		}
		if !testkit.receive_diagnostics(client, quiet) {
			testing.expectf(client.t, strings.contains(messages, expected), "got %q", messages, loc = loc)
			return
		}
	}
}

@(test)
packages_that_use_each_other_all_show_their_missing_imports :: proc(t: ^testing.T) {
	client := open_checked(t, `
=== game/player.odin
package game

import "../mat"
=== app/main.odin
package app

import "../game"
import "../mat"
`)
	defer testkit.disconnect(client)
	testkit.open_document(client, "app/main.odin", "package app\n\nimport \"../game\"\nimport \"../mat\"\n")
	expect_diagnostics(client, `
=== game/player.odin
package game

<error: Path does not exist|import "../mat"|>
=== app/main.odin
package app

import "../game"
<error: Path does not exist|import "../mat"|>
`)
}

@(test)
a_half_typed_package_name_does_not_split_the_package :: proc(t: ^testing.T) {
	client := open_checked(t, HEALING)
	defer testkit.disconnect(client)
	testkit.open_document(client, "new.odin", "package ga\n")
	messages := expect_message(client, "Different package name")
	testing.expectf(t, !strings.contains(messages, "Undeclared"), "got %q", messages)
}

@(test)
a_second_main_is_reported_even_once_it_is_saved :: proc(t: ^testing.T) {
	client := open_checked(t, HEALING)
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, HEALING)
	code := "package game\n\nmain :: proc() { heal() }\n"
	testkit.open_document(client, "new.odin", code)
	testkit.save_document(client, "new.odin")
	testkit.change_document(client, "new.odin", strings.concatenate({code, "\n"}, context.temp_allocator))
	testkit.save_document(client, "new.odin")
	expect_message(client, "Redeclaration of 'main'")
}

@(test)
programs_inside_raw_strings_are_not_programs :: proc(t: ^testing.T) {
	project := `
=== menu.odin
package game

MENU :: ~
main :: proc() {}
~

open :: proc() { heal() }
=== player.odin
package game

PLAYER :: ~
main :: proc() {}
~

heal :: proc() {}
`
	source, _ := strings.replace_all(project, "~", "`", context.temp_allocator)
	client := open_checked(t, source)
	defer testkit.disconnect(client)
	expect_no_diagnostics(client, source)
}

@(test)
unusual_paths_and_characters_do_not_shift_errors :: proc(t: ^testing.T) {
	file := `größe & länge/my "file" 1.odin` when ODIN_OS != .Windows else `größe & länge/my 'file' 1.odin`
	client := open_checked(t, fmt.tprintf("\n=== %s\npackage game\n\n/* 🙂 */ größe: int = \"zwölf 🙂\"\n", file), encodings = {"utf-16"})
	defer testkit.disconnect(client)
	testing.expect_value(t, client.capabilities.position_encoding, "utf-16")
	expect_diagnostics(client, fmt.tprintf("\n=== %s\npackage game\n\n/* 🙂 */ größe: int = <error: Cannot convert|\"zwölf 🙂\"|>\n", file))
}

@(test)
an_unsaved_new_file_belongs_to_its_package :: proc(t: ^testing.T) {
	client := open_checked(t, `
package game

main :: proc() { heal() }
`)
	defer testkit.disconnect(client)
	expect_diagnostics(client, `
package game

main :: proc() { <error: Undeclared name: heal|heal|>() }
`)
	type_in_editor(client, `
=== player.odin
+package game
+
+heal :: proc() {}
`)
	expect_no_diagnostics(client, `
=== main.odin
package game

main :: proc() { heal() }
=== player.odin
package game

heal :: proc() {}
`)
}

@(test)
closing_without_saving_brings_back_the_errors_of_the_saved_text :: proc(t: ^testing.T) {
	client := open_checked(t, `
=== main.odin
package game

main :: proc() { heal(5) }
=== player.odin
package game

heal :: proc(amount: int) {}
`)
	defer testkit.disconnect(client)
	type_in_editor(client, `
=== player.odin
 package game

-heal :: proc(amount: int) {}
+heal :: proc(amount: string) {}
`)
	expect_diagnostics(client, `
package game

main :: proc() { heal(<error: Cannot convert|5|>) }
`)
	testkit.close_document(client, "player.odin")
	expect_no_diagnostics(client, `
package game

main :: proc() { heal(5) }
`)
}

@(test)
errors_leave_with_the_last_open_file_or_the_deleted_one :: proc(t: ^testing.T) {
	client := open_checked(t, `
=== main.odin
package game

lives: int = "three"
=== player.odin
package game

score: int = "one"
`)
	defer testkit.disconnect(client)
	expect_diagnostics(client, `
=== main.odin
package game

lives: int = <error: Cannot convert|"three"|>
=== player.odin
package game

score: int = <error: Cannot convert|"one"|>
`)
	_ = os.remove(testkit.path_in(client.directory, "player.odin", context.temp_allocator))
	events := []lsp.File_Event{{testkit.uri_in(client, "player.odin"), .Deleted}}
	testkit.notify(client, "workspace/didChangeWatchedFiles", lsp.Did_Change_Watched_Files_Params{events})
	expect_diagnostics(client, `
=== main.odin
package game

lives: int = <error: Cannot convert|"three"|>
=== player.odin
package game

score: int = "one"
`)
	testkit.close_document(client, "main.odin")
	expect_no_diagnostics(client, `
package game

lives: int = "three"
`)
}

@(test)
a_message_names_the_other_place :: proc(t: ^testing.T) {
	client := open_checked(t, `
=== main.odin
package game

heal :: proc() {}
=== player.odin
package game

heal :: proc() {}
`)
	defer testkit.disconnect(client)
	expect_diagnostics(client, `
=== main.odin
package game

heal :: proc() {}
=== player.odin
package game

<error: Redeclaration|heal|> :: proc() {}
`)
	related := client.diagnostics["player.odin"].items[0].related_information
	if testing.expect_value(t, len(related), 1) {
		testing.expect_value(t, testkit.document_path(client, related[0].location.uri), "main.odin")
		code := testkit.code_at(client, "main.odin")
		start := text.offset_at(code, text.line_starts(code, context.temp_allocator), related[0].location.range.start, client.encoding)
		testing.expect(t, strings.has_prefix(code[start:], "heal :: proc()"))
	}
}

@(test)
opened_libraries_stay_quiet :: proc(t: ^testing.T) {
	client := open_checked(t, `
=== main.odin
package game

import "core:strings"

shout :: proc(name: string) -> string { return strings.to_upper(name) }
=== ravenls.json5
{"check_flags": ["-vet", "-strict-style"]}
`)
	defer testkit.disconnect(client)
	context.allocator = context.temp_allocator
	for path in ([]string{"core/strings/builder.odin", "core/os/file_windows.odin", "vendor/raylib/raylib.odin", "base/runtime/core.odin", "base/builtin/builtin.odin"}) {
		full_path, _ := os.join_path({ODIN_ROOT, path}, context.allocator)
		code, error := os.read_entire_file(full_path, context.allocator)
		testing.expect_value(t, error, nil)
		uri := strings.concatenate({"file://", full_path})
		testkit.notify(client, "textDocument/didOpen", lsp.Did_Open_Params{{uri, "odin", 1, string(code)}})
	}
	expect_no_diagnostics(client, `
package game

import "core:strings"

shout :: proc(name: string) -> string { return strings.to_upper(name) }
`)
	for path, published in client.diagnostics {
		for item in published.items {
			testing.expectf(t, item.severity == .Hint, "%s has a problem: %s", path, item.message)
		}
	}
}

@(test)
thousands_of_errors_do_not_overwhelm_the_editor :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := strings.builder_make()
	strings.write_string(&code, "package game\n")
	for i in 0 ..< 3_000 {
		fmt.sbprintf(&code, "step%d :: proc() {{ missing%d() }}\n", i, i)
	}
	client := open_checked(t, strings.to_string(code))
	defer testkit.disconnect(client)
	for len(client.diagnostics["main.odin"].items) == 0 {
		if !testing.expect(t, testkit.receive_diagnostics(client, testkit.DIAGNOSTICS_TIMEOUT)) {
			return
		}
	}
	testing.expect_value(t, len(client.diagnostics["main.odin"].items), 1_000)
}
