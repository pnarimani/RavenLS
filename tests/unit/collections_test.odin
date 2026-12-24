package unit_tests

import "../../src/lsp"
import "../../src/workspace"
import "../testkit"
import "core:encoding/json"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
ADD :: "Add collection"

@(private = "file")
KIT_UI :: `
=== main.odin
package game

import gui "kit:<|>ui"
`

@(private = "file")
UI_PACKAGE :: `
=== libs/kit/ui/ui.odin
package ui
`

@(private = "file")
expect_offered :: proc(target: testkit.Target, source: string, expected: []string, loc := #caller_location) {
	testkit.expect_offered_fixes(target, source, ADD, expected, loc)
}

@(private = "file")
project :: proc(main: string, others: ..string) -> string {
	source := strings.builder_make(context.temp_allocator)
	strings.write_string(&source, main)
	for other in others {
		strings.write_string(&source, strings.trim_prefix(other, "\n") if strings.has_suffix(strings.to_string(source), "\n") else other)
	}
	return strings.to_string(source)
}

@(test)
a_folder_with_the_name_of_the_collection_is_added_to_a_new_settings_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(project(KIT_UI, UI_PACKAGE))
	testing.expect_value(t, problem, "")
	options := testkit.with_index(testkit.default_options())
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	testkit.wait_for_index(client)
	expect_command_fix(client, `Add collection "kit": "libs/kit"`, `
=== main.odin
 package game

 import gui "kit:<|>ui"
=== odinls.json
+{
+	"collections": {"kit": "libs/kit"}
+}
`)
}

@(test)
a_collection_is_added_to_the_settings_file_that_is_there :: proc(t: ^testing.T) {
	expect_command_fix(t, `Add collection "kit": "libs/kit"`, `
=== main.odin
 package game

 import gui "kit:<|>ui"
=== libs/kit/ui/ui.odin
 package ui
=== odinls.json
 {
 	// the libraries of the tests
 	"odin_root": "$ODIN",
 	"collections": {
-		"engine": "engine", // ours
+		"engine": "engine", // ours
+		"kit": "libs/kit",
 	},
 }
`)
	expect_command_fix(t, `Add collection "kit": "libs/kit"`, `
=== main.odin
 package game

 import gui "kit:<|>ui"
=== libs/kit/ui/ui.odin
 package ui
=== odinls.json
-{"odin_root": "$ODIN"}
+{"odin_root": "$ODIN", "collections": {"kit": "libs/kit"}}
`)
}

@(test)
the_entry_is_offered_anywhere_on_the_import :: proc(t: ^testing.T) {
	for place in ([]string{
		"<|>import gui \"kit:ui\"",
		"imp<|>ort gui \"kit:ui\"",
		"import g<|>ui \"kit:ui\"",
		"import gui <|>\"kit:ui\"",
		"import gui \"kit:ui\"<|>",
		"@(require)\nimport <|>_ \"kit:ui\"",
		"import <|>\"kit:ui\" // the widgets",
		"when ODIN_DEBUG {\n\timport gui \"kit:u<|>i\"\n}",
		"import gui `kit:u<|>i`",
	}) {
		expect_offered(t, project("\n=== main.odin\npackage game\n\n", place, "\n", UI_PACKAGE), {`> Add collection "kit": "libs/kit"`})
	}
}

@(test)
nothing_is_offered_away_from_such_an_import :: proc(t: ^testing.T) {
	for source in ([]string{
		"package game\n<|>\nimport gui \"kit:ui\"\n",
		"package game\n\nimport gui \"kit:ui\"\n\nmain :: proc() {<|>}\n",
		"package game\n\nimport gui \"kit:ui<|>\n",
		"package game\n\nimport <|>\"\"\n",
		"package game\n\nimport <|>\"kit:\"\n",
		"package game\n\nimport <|>\"kit:/ui\"\n",
		"package game\n\nimport <|>\"./kit\"\n",
		"package game\n\nimport <|>\"core:fmt\"\n",
		"package game\n\nimport <|>\"vendr:raylib\"\n",
		"package game\n\nforeign import lib <|>\"kit:ui\"\n",
	}) {
		expect_offered(t, project("\n=== main.odin\n", source, UI_PACKAGE), nil)
	}
}

@(test)
a_configured_collection_gets_nothing_even_without_its_folder :: proc(t: ^testing.T) {
	client := testkit.start_indexed_server(t, project(KIT_UI, UI_PACKAGE), `"collections": {"kit": "not/there"}`)
	defer testkit.disconnect(client)
	expect_offered(client, KIT_UI, nil)
	expect_offered(t, "\n=== main.odin\npackage game\n\nimport <|>\"shared:ui\"\n=== libs/shared/ui/ui.odin\npackage ui\n", nil)
}

@(test)
a_name_that_the_compiler_keeps_for_itself_is_never_offered :: proc(t: ^testing.T) {
	for name in ([]string{"base", "core", "vendor", "system", "_", "1kit"}) {
		source := project("\n=== main.odin\npackage game\n\nimport <|>\"", name, ":ui\"\n=== libs/", name, "/ui/ui.odin\npackage ui\n")
		expect_offered(t, source, nil)
	}
}

@(test)
several_folders_are_offered_from_the_closest_on :: proc(t: ^testing.T) {
	expect_offered(t, project(KIT_UI, `
=== deep/er/kit/ui/ui.odin
package ui
=== libs/b/kit/ui/ui.odin
package ui
=== libs/a/kit/ui/ui.odin
package ui
=== kit/ui/ui.odin
package ui
`), {
		`Add collection "kit": "kit"`,
		`Add collection "kit": "deep/er/kit"`,
		`Add collection "kit": "libs/a/kit"`,
		`Add collection "kit": "libs/b/kit"`,
	})
}

@(test)
folders_with_the_imported_package_hide_the_others :: proc(t: ^testing.T) {
	expect_offered(t, project(KIT_UI, `
=== kit/sound/sound.odin
package sound
=== libs/kit/ui/ui.odin
package ui
=== other/kit/ui/deeper/deeper.odin
package deeper
`), {`> Add collection "kit": "libs/kit"`})
}

@(test)
folders_without_the_imported_package_are_offered_when_no_other_has_it :: proc(t: ^testing.T) {
	expect_offered(t, project(KIT_UI, `
=== libs/kit/sound/sound.odin
package sound
`), {`Add collection "kit": "libs/kit"`})
	expect_offered(t, project(KIT_UI, `
=== kit/kit.odin
package kit
=== libs/kit/deep/deeper/deeper.odin
package deeper
`), {`Add collection "kit": "kit"`, `Add collection "kit": "libs/kit"`})
}

@(test)
a_folder_inside_a_folder_of_the_same_name_is_one_more :: proc(t: ^testing.T) {
	expect_offered(t, project(KIT_UI, `
=== kit/kit/ui/ui.odin
package ui
`), {`> Add collection "kit": "kit/kit"`})
}

@(test)
the_root_of_a_collection_is_a_folder_with_a_package_of_its_own :: proc(t: ^testing.T) {
	expect_offered(t, project("\n=== main.odin\npackage game\n\nimport <|>\"kit:.\"\n", `
=== libs/kit/kit.odin
package kit
=== more/kit/ui/ui.odin
package ui
`), {`> Add collection "kit": "libs/kit"`})
}

@(test)
a_path_with_dots_and_slashes_is_followed :: proc(t: ^testing.T) {
	for path in ([]string{"kit:./ui", "kit:ui/", "kit:sound/../ui"}) {
		source := project("\n=== main.odin\npackage game\n\nimport <|>\"", path, "\"\n=== kit/ui/ui.odin\npackage ui\n=== more/kit/sound/sound.odin\npackage sound\n")
		expect_offered(t, source, {`> Add collection "kit": "kit"`})
	}
}

@(test)
a_folder_that_would_make_a_package_import_itself_is_left_out :: proc(t: ^testing.T) {
	expect_offered(t, `
=== libs/kit/ui/button.odin
package ui

import <|>"kit:ui"
=== other/kit/sound/sound.odin
package sound
`, {`Add collection "kit": "other/kit"`})
	expect_offered(t, `
=== libs/kit/kit.odin
package kit

import <|>"kit:."
`, nil)
	expect_offered(t, `
=== libs/kit/sound/sound.odin
package sound

import <|>"kit:ui"
=== libs/kit/ui/ui.odin
package ui
`, {`> Add collection "kit": "libs/kit"`})
}

@(test)
hidden_and_excluded_folders_are_not_offered :: proc(t: ^testing.T) {
	client := testkit.start_indexed_server(t, project(KIT_UI, `
=== .deps/kit/ui/ui.odin
package ui
=== vendored/kit/ui/ui.odin
package ui
=== libs/kit/ui/ui.odin
package ui
`), `"exclude": ["vendored"], "collections": {"deps": ".deps", "third": "vendored"}`)
	defer testkit.disconnect(client)
	expect_offered(client, KIT_UI, {`> Add collection "kit": "libs/kit"`})
}

@(test)
names_are_compared_exactly :: proc(t: ^testing.T) {
	expect_offered(t, project(KIT_UI, `
=== Kit/ui/ui.odin
package ui
=== kits/ui/ui.odin
package ui
=== my_kit/ui/ui.odin
package ui
`), nil)
}

@(test)
names_and_folders_may_have_spaces_and_other_letters :: proc(t: ^testing.T) {
	expect_command_fix(t, `Add collection "mein kït": "die bibliotheken/mein kït"`, `
=== main.odin
 package game

 import gui "mein <|>kït:ui"
=== die bibliotheken/mein kït/ui/ui.odin
 package ui
=== odinls.json
-{"odin_root": "$ODIN"}
+{"odin_root": "$ODIN", "collections": {"mein kït": "die bibliotheken/mein kït"}}
`)
}

@(test)
a_linked_folder_is_offered_by_its_name_in_the_workspace :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	outside, problem := testkit.parse_project("\n=== ui/ui.odin\npackage ui\n")
	testing.expect_value(t, problem, "")
	elsewhere := testkit.create_directory(outside)
	defer testkit.remove_directory(elsewhere)
	expect_offered(t, project(KIT_UI, "\n=== libs/readme.md\n\n=== libs/kit -> ", elsewhere, "\n"), {`> Add collection "kit": "libs/kit"`})
}

@(test)
folders_of_every_workspace_folder_are_offered_from_the_settings_folder :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(`
=== game/main.odin
package game

import gui "kit:<|>ui"
=== game/odinls.json
{}
=== tools/kit/ui/ui.odin
package ui
`)
	testing.expect_value(t, problem, "")
	options := testkit.with_index(testkit.default_options())
	options.folder = "game"
	options.more_folders = {"tools"}
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	testkit.wait_for_index(client)
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, "game/main.odin")},
		range         = {{2, 14}, {2, 14}},
	}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	titles := make([dynamic]string)
	for action in actions {
		if strings.has_prefix(action.title, ADD) {
			append(&titles, action.title)
		}
	}
	testing.expectf(t, len(titles) == 1 && titles[0] == `Add collection "kit": "../tools/kit"`, "got %q", titles)
}

@(test)
unsaved_text_is_enough :: proc(t: ^testing.T) {
	client := testkit.start_indexed_server(t, project("\n=== main.odin\npackage game\n", UI_PACKAGE))
	defer testkit.disconnect(client)
	testkit.type_in_editor(client, `
=== main.odin
 package game
+
+import gui "kit:ui"
`)
	expect_offered(client, `
=== main.odin
package game

import gui "kit:<|>ui"
`, {`> Add collection "kit": "libs/kit"`})
}

@(test)
an_editor_that_cannot_run_commands_gets_no_entry :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(project(KIT_UI, UI_PACKAGE))
	for support in ([][2]bool{{true, true}, {true, false}, {false, true}}) {
		options := testkit.with_index(testkit.default_options())
		options.odin_root = testkit.fixture_root()
		options.lacks_commands, options.lacks_literals = support[0], support[1]
		client := testkit.start_in_process_server(t, files, options)
		defer testkit.disconnect(client)
		testkit.wait_for_index(client)
		if support == {true, true} {
			expect_offered(client, KIT_UI, nil)
		} else {
			expect_offered(client, KIT_UI, {`> Add collection "kit": "libs/kit"`})
		}
	}
}

@(test)
a_settings_file_that_cannot_be_read_is_not_offered_a_change :: proc(t: ^testing.T) {
	client := testkit.start_indexed_server(t, project(KIT_UI, UI_PACKAGE))
	defer testkit.disconnect(client)
	expect_offered(client, KIT_UI, {`> Add collection "kit": "libs/kit"`})
	testkit.change_on_disk(client, "odinls.json", "{\"collections\": ")
	testkit.wait_for_index(client)
	expect_offered(client, KIT_UI, nil)
}

@(private = "file")
command_client :: proc(t: ^testing.T, files: string) -> ^testkit.Client {
	return testkit.start_indexed_server(t, files)
}

@(private = "file")
run_add :: proc(client: ^testkit.Client, name, directory: string) -> i64 {
	object := make(json.Object)
	document := make(json.Object)
	document["uri"] = json.String(testkit.uri_in(client, "main.odin"))
	object["textDocument"] = document
	object["name"] = json.String(name)
	object["directory"] = json.String(directory)
	arguments := make([]json.Value, 1)
	arguments[0] = object
	return testkit.send_request(client, "workspace/executeCommand", lsp.Execute_Command_Params{"odinls.addCollection", arguments})
}

@(private = "file")
folder_in :: proc(client: ^testkit.Client, path: string) -> string {
	return testkit.path_in(client.directory, path)
}

@(private = "file")
settings_of :: proc(client: ^testkit.Client) -> string {
	return testkit.read_file(client.directory, workspace.CONFIG_NAME)
}

@(test)
the_command_refuses_what_it_should_not_write :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := command_client(t, project(KIT_UI, UI_PACKAGE))
	defer testkit.disconnect(client)
	before := settings_of(client)
	outside := testkit.create_directory(nil)
	defer testkit.remove_directory(outside)
	refused := [][2]string{
		{"core", folder_in(client, "libs/kit")},
		{"vendor", folder_in(client, "libs/kit")},
		{"base", folder_in(client, "libs/kit")},
		{"a=b", folder_in(client, "libs/kit")},
		{"a:b", folder_in(client, "libs/kit")},
		{"", folder_in(client, "libs/kit")},
		{"kit", outside},
		{"kit", folder_in(client, "libs/kit/missing")},
		{"kit", folder_in(client, "libs/kit/../../..")},
		{"kit", folder_in(client, "main.odin")},
		{"kit", "libs/kit"},
	}
	for arguments in refused {
		expect_error(client, run_add(client, arguments[0], arguments[1]), .Invalid_Params)
	}
	testing.expect_value(t, settings_of(client), before)
}

@(test)
the_command_leaves_a_collection_that_is_there_already :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := command_client(t, project(KIT_UI, UI_PACKAGE))
	defer testkit.disconnect(client)
	configured := testkit.odin_root_config(testkit.fixture_root(), `"collections": {"kit": "elsewhere"}`)
	testkit.write_file(client.directory, workspace.CONFIG_NAME, configured)
	answer, _ := testkit.wait_for_answer(client, run_add(client, "kit", folder_in(client, "libs/kit")))
	testing.expect_value(t, answer.error, "")
	testing.expect_value(t, settings_of(client), configured)
}

@(test)
a_linked_settings_file_stays_a_link_and_keeps_its_permissions :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		context.allocator = context.temp_allocator
		root := testkit.odin_root_config(testkit.fixture_root())
		client := command_client(t, project(KIT_UI, UI_PACKAGE))
		defer testkit.disconnect(client)
		config, shared := folder_in(client, workspace.CONFIG_NAME), folder_in(client, "shared/settings.json")
		testkit.write_file(client.directory, "shared/settings.json", root)
		testing.expect_value(t, os.remove(config), nil)
		testing.expect_value(t, os.symlink("shared/settings.json", config), nil)
		permissions := os.Permissions{.Read_User, .Write_User, .Read_Group}
		testing.expect_value(t, os.chmod(shared, permissions), nil)
		answer, _ := testkit.wait_for_answer(client, run_add(client, "kit", folder_in(client, "libs/kit")))
		testing.expect_value(t, answer.error, "")
		info, error := os.lstat(config, context.temp_allocator)
		testing.expect_value(t, error, nil)
		testing.expect_value(t, info.type, os.File_Type.Symlink)
		written, _ := os.stat(shared, context.temp_allocator)
		testing.expect_value(t, written.mode, permissions)
		testing.expect(t, strings.contains(testkit.read_file(client.directory, "shared/settings.json"), `"kit": "libs/kit"`))
		entries, _ := os.read_all_directory_by_path(folder_in(client, "shared"), context.temp_allocator)
		testing.expect_value(t, len(entries), 1)
	}
}

@(test)
a_settings_file_that_cannot_be_written_is_reported :: proc(t: ^testing.T) {
	when ODIN_OS != .Windows {
		context.allocator = context.temp_allocator
		client := command_client(t, project(KIT_UI, UI_PACKAGE))
		defer testkit.disconnect(client)
		config := folder_in(client, workspace.CONFIG_NAME)
		before := settings_of(client)
		testing.expect_value(t, os.chmod(config, {.Read_User}), nil)
		answer, _ := testkit.wait_for_answer(client, run_add(client, "kit", folder_in(client, "libs/kit")))
		testing.expect_value(t, answer.error, "")
		message, shown := testkit.wait_for_call(client, .Notification, "window/showMessage", 10 * time.Second)
		testing.expectf(t, shown && strings.contains(message.params, "odinls.json"), "got %q", message.params)
		testing.expect_value(t, settings_of(client), before)
		testing.expect_value(t, os.chmod(config, {.Read_User, .Write_User}), nil)
	}
}
