#+build windows
package unit_tests

import "../../src/arenas"
import "../../src/lsp"
import "../../src/syntax"
import "../../src/workspace"
import "../testkit"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
files_below_a_replaced_folder_keep_the_name_the_editor_gave_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)
	sources: workspace.Sources
	workspace.init_sources(&sources, &pool)
	defer workspace.destroy_sources(&sources)
	workspace.use_aliases(&sources, {{`P:\`, `C:\real\game`}, {`C:\link`, `E:\`}})
	for c in ([][2]string{
		{`C:\real\game\main.odin`, "file:///P%3A/main.odin"},
		{`C:\real\game\ui\ui.odin`, "file:///P%3A/ui/ui.odin"},
		{`C:\real\game`, "file:///P%3A/"},
		{`C:\real\game2\main.odin`, "file:///C%3A/real/game2/main.odin"},
		{`E:\main.odin`, "file:///C%3A/link/main.odin"},
		{`E:\`, "file:///C%3A/link"},
	}) {
		testing.expect_value(t, workspace.uri_in_editor(&sources, c[0]), c[1])
	}
	settings := workspace.Settings{}
	settings.roots = {`C:\real\game`, `E:\`}
	for c in ([][2]string{
		{"file:///P%3A/kit/main.odin", `C:\real\game\kit`},
		{"file:///P%3A/main.odin", `C:\real\game`},
		{"file:///C%3A/link/kit/main.odin", `E:\kit`},
		{"file:///C%3A/link/main.odin", `E:\`},
	}) {
		file := syntax.create(&pool, `F:\elsewhere\main.odin`, 1, "package main\n", c[0])
		defer syntax.release(file)
		testing.expect_value(t, workspace.directory_in_editor(&sources, &settings, file), c[1])
	}
}

@(test)
a_type_is_offered_with_the_name_of_its_package_in_a_drive_root :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	drive := testkit.unused_drive()
	testing.expect(t, drive != "", "no drive letter is free")
	client := testkit.start_server_in(t, drive, testkit.default_options())
	defer testkit.disconnect(client)
	expect_completions(client, `
=== engine/engine.odin
package engine

Rocket :: struct {}
=== ship/ship.odin
package ship

import "../engine"

Part :: union { engine.Rocket, int }
=== main.odin
package game

import "ship"

main :: proc() {
	part: ship.Part
	part.<|>
}
`, {"(engine.Rocket)"})
	expect_completions(client, `
=== shape.odin
package game

Shape :: struct {}
=== tools/any/any.odin
package any_shape

import game "../.."

Any :: union { game.Shape, int }
=== tools/main.odin
package tools

import "any"

main :: proc() {
	value: any.Any
	value.<|>
}
`, {"(game.Shape)"})
}

@(test)
a_package_on_another_drive_is_not_offered_for_import :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	drive := testkit.unused_drive()
	testing.expect(t, drive != "", "no drive letter is free")
	other := testkit.unused_drive(rune(drive[0]))
	testing.expect(t, other != "", "only one drive letter is free")
	client := testkit.start_server_in(t, drive, testkit.default_options())
	defer testkit.disconnect(client)
	added := lsp.Did_Change_Workspace_Folders_Params{}
	added.event.added = {{workspace.uri_from_path(other), "other"}}
	testkit.notify(client, "workspace/didChangeWorkspaceFolders", added)
	testkit.notify(client, "textDocument/didOpen", lsp.Did_Open_Params{{workspace.uri_from_path(strings.concatenate({other, "kit\\kit.odin"})), "odin", 1, "package kit\n\nquux_far :: proc() {}\n\nPaint :: struct {}\n\nquux_far_call :: proc(text: string) {}\n"}})
	testkit.open_document(client, "near/near.odin", "package near\n\nquux_near :: proc() {}\n\nquux_near_call :: proc(text: string) {}\n")
	wait_for_symbol(client, "quux_near")
	wait_for_symbol(client, "quux_far")
	expect_completions(client, "=== code.odin\npackage game\n\nmain :: proc() {\n\tquux_<|>\n}\n", {"near.quux_near"}, {"kit.quux_far", ".quux_far"})
	expect_completions(client, "=== import.odin\npackage game\n\nimport \"<|>\"\n", {"near"}, {"", "kit", strings.concatenate({"../", other[:2], "/kit"})})
	expect_completions(client, "=== member.odin\npackage game\n\ncall :: proc(text: string) {\n\ttext.quux_<|>\n}\n", {"quux_near_call"}, {"quux_far_call"})
	testkit.expect_offered_fixes(client, "=== near.odin\npackage game\n\nnear_by :: proc() {\n\tne<|>ar.quux_near()\n}\n", "Import", {`> Import "near"`})
	testkit.expect_offered_fixes(client, "=== far.odin\npackage game\n\nfar_away :: proc() {\n\tk<|>it.quux_far()\n}\n", "Import", nil)
}

@(test)
a_definition_on_a_share_names_its_server :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("\n=== main.odin\npackage game\n\nx := total\n=== other.odin\npackage game\n\ntotal :: 1\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, testkit.fixture_root())
	shared := strings.concatenate({`\\127.0.0.1\`, directory[:1], "$", directory[2:]})
	if !os.is_directory(shared) {
		return
	}
	client := testkit.start_server_in(t, shared, testkit.default_options())
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", "package game\n\nx := total\n")
	params := lsp.Text_Document_Position_Params{text_document = {testkit.uri_in(client, "main.odin")}, position = {2, 6}}
	answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "textDocument/definition", params))
	testing.expectf(t, strings.contains(answer.result, `"file://127.0.0.1/`) && strings.contains(answer.result, "/other.odin"), "got %s", answer.result)
}

@(private = "file")
on_a_drive :: proc(t: ^testing.T, source: string, use: proc(client: ^testkit.Client)) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(source)
	testing.expect_value(t, problem, "")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, testkit.fixture_root())
	root, is_mapped := testkit.map_drive(directory)
	if !testing.expect(t, is_mapped, "no drive letter is free") {
		return
	}
	defer testkit.unmap_drive(root)
	options := testkit.with_index(testkit.default_options())
	client := testkit.connect_in_process(t, nil, options, root)
	defer testkit.disconnect(client)
	if testkit.initialize(client, options) {
		testkit.wait_for_index(client)
		use(client)
	}
}

@(test)
a_definition_on_a_replaced_drive_names_the_file_as_the_editor_does :: proc(t: ^testing.T) {
	on_a_drive(t, "\n=== main.odin\npackage game\n\nx := total\n=== other.odin\npackage game\n\ntotal :: 1\n", proc(client: ^testkit.Client) {
		testkit.open_document(client, "main.odin", "package game\n\nx := total\n")
		params := lsp.Text_Document_Position_Params{text_document = {testkit.uri_in(client, "main.odin")}, position = {2, 6}}
		id := testkit.send_request(client, "textDocument/definition", params)
		answer, _ := testkit.wait_for_answer(client, id)
		expected := testkit.uri_in(client, "other.odin")
		testing.expectf(client.t, strings.contains(answer.result, expected), "%s is not in %s", expected, answer.result)
	})
}

@(test)
libraries_on_a_replaced_drive_keep_the_name_of_the_drive :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	libraries, _ := testkit.parse_project("\n=== odin/base/runtime/runtime.odin\npackage runtime\n=== odin/core/tools/tools.odin\npackage tools\n\ntotal :: 1\n=== kit/kit.odin\npackage kit\n\ncount :: 2\n")
	elsewhere := testkit.create_directory(libraries)
	defer testkit.remove_directory(elsewhere)
	root, is_mapped := testkit.map_drive(elsewhere)
	if !testing.expect(t, is_mapped, "no drive letter is free") {
		return
	}
	defer testkit.unmap_drive(root)
	source := "package game\n\nimport \"core:tools\"\nimport kit \"kit:.\"\n\nx := tools.total\ny := kit.count\n"
	files, _ := testkit.parse_project(strings.concatenate({"\n=== main.odin\n", source}))
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, strings.concatenate({root, "odin"}), fmt.tprintf(`"collections": {{"kit": %q}}`, strings.concatenate({root, "kit"})))
	client := testkit.start_server_in(t, directory, testkit.default_options())
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", source)
	for c in ([]struct {
		line: u32,
		path: string,
	}{{5, "odin\\core\\tools\\tools.odin"}, {6, "kit\\kit.odin"}}) {
		params := lsp.Text_Document_Position_Params{text_document = {testkit.uri_in(client, "main.odin")}, position = {c.line, 12}}
		answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "textDocument/definition", params))
		expected := workspace.uri_from_path(strings.concatenate({root, c.path}))
		testing.expectf(t, strings.contains(answer.result, expected), "%s is not in %s", expected, answer.result)
	}
}

@(test)
a_collection_is_added_on_a_replaced_drive :: proc(t: ^testing.T) {
	on_a_drive(t, "\n=== main.odin\npackage game\n\nimport \"kit:ui\"\n=== libs/kit/ui/ui.odin\npackage ui\n", proc(client: ^testkit.Client) {
		context.allocator = context.temp_allocator
		testkit.open_document(client, "main.odin", "package game\n\nimport \"kit:ui\"\n")
		params := lsp.Code_Action_Params{text_document = {testkit.uri_in(client, "main.odin")}, range = {{2, 10}, {2, 10}}}
		params.ctx.only = {lsp.QUICK_FIX}
		actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
		is_offered := false
		for action in actions {
			command := action.command.? or_continue
			is_offered = true
			testkit.request_result(client, "workspace/executeCommand", lsp.Execute_Command_Params{command.command, command.arguments}, json.Value)
		}
		testing.expect(client.t, is_offered, "no collection was offered")
		settings := testkit.read_file(client.directory, workspace.CONFIG_NAME)
		testing.expectf(client.t, strings.contains(settings, `"kit": "libs/kit"`), "got %s", settings)
	})
}
