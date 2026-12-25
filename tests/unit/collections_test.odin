package unit_tests

import "../../src/lsp"
import "../../src/workspace"
import "../testkit"
import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
ADD :: "Add collection"

@(private = "file")
SETTINGS_MESSAGE_WAIT :: 10 * time.Second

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
=== ravenls.json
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
=== ravenls.json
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
=== ravenls.json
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
		"package game\n\nforeign import lib <|>\"system:kit\"\n",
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
=== ravenls.json
-{"odin_root": "$ODIN"}
+{"odin_root": "$ODIN", "collections": {"mein kït": "die bibliotheken/mein kït"}}
`)
}

@(test)
a_linked_folder_is_offered_by_its_name_in_the_workspace :: proc(t: ^testing.T) {
	if testkit.symbolic_links_unavailable() {
		return
	}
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
=== game/ravenls.json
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
	testkit.change_on_disk(client, "ravenls.json", "{\"collections\": ")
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
	return testkit.send_request(client, "workspace/executeCommand", lsp.Execute_Command_Params{"ravenls.addCollection", arguments})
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
		{"kit", strings.concatenate({folder_in(client, "libs/kit"), "\x00/more"})},
	}
	when ODIN_OS != .Windows {
		testing.expect_value(t, os.make_directory(folder_in(client, "libs/a\tb")), nil)
		expect_error(client, run_add(client, "kit", folder_in(client, "libs/a\tb")), .Invalid_Params)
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
	if testkit.symbolic_links_unavailable() {
		return
	}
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
		message, shown := testkit.wait_for_call(client, .Notification, "window/showMessage", SETTINGS_MESSAGE_WAIT)
		testing.expectf(t, shown && strings.contains(message.params, "ravenls.json"), "got %q", message.params)
		testing.expect_value(t, settings_of(client), before)
		testing.expect_value(t, os.chmod(config, {.Read_User, .Write_User}), nil)
	}
}

@(test)
only_the_ten_closest_folders_are_offered :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := strings.builder_make()
	strings.write_string(&source, "\n=== main.odin\npackage game\n\nimport <|>\"kit:ui\"\n")
	expected := make([dynamic]string)
	for letter in "abcdefghijkl" {
		fmt.sbprintf(&source, "=== %r/kit/ui/ui.odin\npackage ui\n=== deep/%r/kit/ui/ui.odin\npackage ui\n", letter, letter)
		if letter <= 'j' {
			append(&expected, fmt.aprintf(`Add collection "kit": "%r/kit"`, letter))
		}
	}
	expect_offered(t, strings.to_string(source), expected[:])
	for letter in "abcdefghijkl" {
		fmt.sbprintf(&source, "=== near_%r/kit/other/other.odin\npackage other\n", letter)
	}
	expect_offered(t, strings.to_string(source), expected[:])
	without, _ := strings.replace_all(strings.to_string(source), "kit:ui", "kit:none")
	clear(&expected)
	for letter in "abcdefghij" {
		append(&expected, fmt.aprintf(`Add collection "kit": "%r/kit"`, letter))
	}
	expect_offered(t, without, expected[:])
}

@(test)
a_foreign_import_of_an_unknown_collection_gets_the_same_entry :: proc(t: ^testing.T) {
	libraries := `
=== libs/kit/lib/foo.a
a library
=== libs/kit/bind.odin
package kit
=== other/kit/sound/sound.odin
package sound
`
	for place in ([]string{
		"foreign import lib <|>\"kit:lib/foo.a\"",
		"foreign imp<|>ort lib \"kit:lib/foo.a\"",
		"foreign import lib {\n\t\"system:c\",\n\t<|>\"kit:lib/foo.a\",\n}",
		"when ODIN_OS == .Darwin {\n\tforeign import lib \"kit:lib/<|>foo.a\"\n} else {\n\tforeign import lib \"system:c\"\n}",
		"when false {\n} else when true {\n\tforeign import <|>\"kit:lib/foo.a\"\n}",
	}) {
		expect_offered(t, project("\n=== main.odin\npackage game\n\n", place, "\n", libraries), {`> Add collection "kit": "libs/kit"`})
	}
	expect_offered(t, project("\n=== main.odin\npackage game\n\nforeign import lib <|>\"kit:lib/bar.a\"\n", libraries), {
		`Add collection "kit": "libs/kit"`,
		`Add collection "kit": "other/kit"`,
	})
}

@(test)
a_workspace_folder_with_the_name_is_added_as_itself :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(`
=== kit/main.odin
package game

import gui "kit:ui"
=== kit/ui/ui.odin
package ui
`)
	testing.expect_value(t, problem, "")
	options := testkit.with_index(testkit.default_options())
	options.folder = "kit"
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	testkit.wait_for_index(client)
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, "kit/main.odin")},
		range         = {{2, 14}, {2, 14}},
	}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	for action in actions {
		command := action.command.? or_continue
		testing.expect_value(t, action.title, `Add collection "kit": "."`)
		testkit.request_result(client, "workspace/executeCommand", lsp.Execute_Command_Params{command.command, command.arguments}, json.Value)
	}
	testing.expect_value(t, testkit.read_file(client.directory, "kit/ravenls.json"), "{\n\t\"collections\": {\"kit\": \".\"}\n}\n")
}

@(test)
a_package_reached_through_a_link_is_not_offered_to_itself :: proc(t: ^testing.T) {
	if testkit.symbolic_links_unavailable() {
		return
	}
	context.allocator = context.temp_allocator
	outside, problem := testkit.parse_project("\n=== ui/ui.odin\npackage ui\n\nimport \"kit:ui\"\n")
	testing.expect_value(t, problem, "")
	elsewhere := testkit.create_directory(outside)
	defer testkit.remove_directory(elsewhere)
	links := project("\n=== libs/kit/readme.md\n\n=== libs/kit/sound/sound.odin\npackage sound\n=== libs/kit/ui -> ", elsewhere, "/ui\n")
	client := testkit.start_indexed_server(t, links)
	defer testkit.disconnect(client)
	testkit.open_document(client, "libs/kit/ui/ui.odin", "package ui\n\nimport \"kit:ui\"\n")
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, "libs/kit/ui/ui.odin")},
		range         = {{2, 10}, {2, 10}},
	}
	params.ctx.only = {lsp.QUICK_FIX}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	for action in actions {
		testing.expectf(t, !strings.has_prefix(action.title, ADD), "offered %q", action.title)
	}
}

@(test)
a_new_package_is_not_offered_to_itself_before_it_is_saved :: proc(t: ^testing.T) {
	client := testkit.start_indexed_server(t, "\n=== libs/kit/sound/sound.odin\npackage sound\n")
	defer testkit.disconnect(client)
	testkit.open_document(client, "libs/kit/ui/fresh.odin", "package ui\n\nimport \"kit:ui\"\n")
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, "libs/kit/ui/fresh.odin")},
		range         = {{2, 10}, {2, 10}},
	}
	params.ctx.only = {lsp.QUICK_FIX}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	for action in actions {
		testing.expectf(t, !strings.has_prefix(action.title, ADD), "offered %q", action.title)
	}
}

@(test)
many_collections_added_at_once_are_all_kept :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.worker_count = 8
	options.odin_root = testkit.fixture_root()
	files, problem := testkit.parse_project(project("\n=== main.odin\npackage game\n", UI_PACKAGE))
	testing.expect_value(t, problem, "")
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	names := make([]string, 24)
	ids := make([]i64, len(names))
	for &name, i in names {
		name = fmt.aprintf("kit%d", i)
		ids[i] = run_add(client, name, folder_in(client, "libs/kit"))
	}
	for id in ids {
		answer, _ := testkit.wait_for_answer(client, id)
		testing.expect_value(t, answer.error, "")
	}
	written := settings_of(client)
	for name in names {
		testing.expectf(t, strings.contains(written, fmt.aprintf(`"%s": "libs/kit"`, name)), "%s is lost: %s", name, written)
	}
}

@(test)
a_reported_change_leaves_no_memory_behind :: proc(t: ^testing.T) {
	tracker: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracker, runtime.heap_allocator(), runtime.heap_allocator())
	defer mem.tracking_allocator_destroy(&tracker)
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(project("\n=== main.odin\npackage game\n", UI_PACKAGE))
	options := testkit.default_options()
	options.odin_root = testkit.fixture_root()
	options.allocator = mem.tracking_allocator(&tracker)
	client := testkit.start_in_process_server(t, files, options)
	answer, _ := testkit.wait_for_answer(client, run_add(client, "kit", folder_in(client, "libs/kit")))
	testing.expect_value(t, answer.error, "")
	testkit.disconnect(client)
	testing.expect_value(t, len(tracker.allocation_map), 0)
}

@(test)
a_settings_link_that_leads_nowhere_is_left_alone :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	when ODIN_OS != .Windows {
		root := workspace.canonical_path(directory)
		testing.expect_value(t, os.symlink("missing.json", testkit.path_in(root, workspace.CONFIG_NAME)), nil)
		_, is_found := workspace.locate_config({root}, testkit.path_in(root, "main.odin"))
		testing.expect(t, !is_found, "the link would be replaced")
	}
}

@(test)
a_new_settings_file_belongs_to_the_innermost_workspace_folder :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	outer := workspace.canonical_path(directory)
	inner := testkit.path_in(outer, "inner")
	testing.expect_value(t, os.make_directory(inner), nil)
	for roots in ([][]string{{outer, inner}, {inner, outer}}) {
		config, _ := workspace.locate_config(roots, testkit.path_in(inner, "main.odin"))
		testing.expect_value(t, config.directory, inner)
	}
}

@(test)
a_failed_write_leaves_no_temporary_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	target := testkit.path_in(directory, workspace.CONFIG_NAME)
	testing.expect_value(t, os.make_directory_all(testkit.path_in(target, "inside")), nil)
	testing.expect(t, workspace.write_config(target, "{}") != "")
	entries, _ := os.read_all_directory_by_path(directory, context.temp_allocator)
	testing.expect_value(t, len(entries), 1)
}
