package unit_tests

import "../../src/lsp"
import "../../src/workspace"
import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
PROJECT :: "\n=== main.odin\npackage game\n\nmain :: proc() {\n\tscore\n}\n=== player.odin\npackage game\n\nscore_old := 1\n"

@(private = "file")
TYPED :: "package game\n\nmain :: proc() {\n\tscore<|>\n}\n"

@(private = "file")
NEWER :: "package game\n\nscore_new := 1\n"

@(private = "file")
start :: proc(t: ^testing.T, watches_files: bool, watches_disk := false) -> ^testkit.Client {
	files, problem := testkit.parse_project(PROJECT)
	testing.expect_value(t, problem, "")
	options := testkit.default_options()
	options.watches_files = watches_files
	options.watches_disk = watches_disk
	return testkit.start_in_process_server(t, files, options)
}

@(private = "file")
is_offered_soon :: proc(client: ^testkit.Client, label: string) -> bool {
	typed, _ := strings.remove(TYPED, "<|>", 1)
	testkit.change_document(client, "main.odin", typed)
	params := lsp.Completion_Params{text_document = {testkit.uri_in(client, "main.odin")}, position = {3, 6}}
	for _ in 0 ..< 300 {
		answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "textDocument/completion", params))
		list: lsp.Completion_List
		if answer.error == "" && lsp.decode(answer.result, &list) {
			for item in list.items {
				if item.label == label {
					return true
				}
			}
		} else if answer.error != "" && testkit.error_code_of(answer) != .Content_Modified {
			return false
		}
		time.sleep(20 * time.Millisecond)
	}
	return false
}

@(test)
completion_reads_a_file_again_only_when_the_editor_reports_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start(t, true)
	defer testkit.stop_server(client)
	for _ in 0 ..< 3 {
		testing.expect(t, testkit.is_completion_offered(client, TYPED, "score_old"))
	}

	testkit.write_file(client.directory, "player.odin", NEWER)
	testing.expect(t, testkit.is_completion_offered(client, TYPED, "score_old"), "completion looked at the disk on its own")

	testkit.tell_changed_on_disk(client, "player.odin")
	testing.expect(t, testkit.is_completion_offered(client, TYPED, "score_new"))
}

@(test)
completion_sees_a_file_replaced_on_disk_that_the_editor_never_reports :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start(t, true, watches_disk = true)
	defer testkit.stop_server(client)
	for _ in 0 ..< 3 {
		testing.expect(t, testkit.is_completion_offered(client, TYPED, "score_old"))
	}
	time.sleep(20 * time.Millisecond)

	testing.expect(t, os.remove(strings.concatenate({client.directory, "/player.odin"})) == nil)
	testkit.write_file(client.directory, "player.odin", NEWER)
	testing.expect(t, is_offered_soon(client, "score_new"), "completion kept what a replaced file held before")
}

@(private = "file")
is_symbol_soon :: proc(client: ^testkit.Client, name: string, is_wanted: bool) -> bool {
	for _ in 0 ..< 300 {
		symbols, _ := testkit.request_result(client, "workspace/symbol", lsp.Workspace_Symbol_Params{name}, []lsp.Workspace_Symbol)
		is_found := false
		for symbol in symbols {
			is_found ||= symbol.name == name
		}
		if is_found == is_wanted {
			return true
		}
		time.sleep(20 * time.Millisecond)
	}
	return false
}

@(test)
folders_and_files_the_editor_never_reports_are_noticed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(PROJECT)
	testing.expect_value(t, problem, "")
	options := testkit.with_index(testkit.default_options())
	options.watches_files = true
	options.watches_disk = true
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.stop_server(client)
	testkit.wait_for_index(client)

	testkit.write_file(client.directory, "kit/inner/deep.odin", "package inner\n\nzebra_first := 1\n")
	testing.expect(t, is_symbol_soon(client, "zebra_first", true), "a new folder was not noticed")
	testkit.write_file(client.directory, "kit/inner/deep.odin", "package inner\n\nzebra_second := 1\n")
	testing.expect(t, is_symbol_soon(client, "zebra_second", true), "a rewritten file was not noticed")
	testing.expect(t, os.rename(testkit.path_in(client.directory, "kit"), testkit.path_in(client.directory, "moved")) == nil)
	testkit.write_file(client.directory, "moved/inner/more.odin", "package inner\n\nzebra_third := 1\n")
	testing.expect(t, is_symbol_soon(client, "zebra_third", true), "a renamed folder was not noticed")
	testing.expect(t, os.remove_all(testkit.path_in(client.directory, "moved")) == nil)
	testing.expect(t, is_symbol_soon(client, "zebra_second", false), "a removed folder was not noticed")
}

@(test)
a_folder_added_to_the_workspace_is_watched_until_it_is_removed_from_disk :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(PROJECT)
	testing.expect_value(t, problem, "")
	options := testkit.with_index(testkit.default_options())
	options.watches_files = true
	options.watches_disk = true
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.stop_server(client)
	testkit.wait_for_index(client)

	added_files, _ := testkit.parse_project("\n=== other.odin\npackage other\n\nyak_first := 1\n")
	added := testkit.create_directory(added_files)
	defer testkit.remove_directory(added)
	params := lsp.Did_Change_Workspace_Folders_Params{}
	params.event.added = {{workspace.uri_from_path(added), "other"}}
	testkit.notify(client, "workspace/didChangeWorkspaceFolders", params)
	testing.expect(t, is_symbol_soon(client, "yak_first", true))

	testkit.write_file(added, "later.odin", "package other\n\nyak_second := 1\n")
	testing.expect(t, is_symbol_soon(client, "yak_second", true), "an added folder was not watched")
	testing.expect(t, os.remove_all(added) == nil)
	testing.expect(t, is_symbol_soon(client, "yak_first", false), "a removed workspace folder was not noticed")
}

@(test)
completion_looks_at_the_disk_for_an_editor_that_watches_nothing :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start(t, false)
	defer testkit.stop_server(client)
	testing.expect(t, testkit.is_completion_offered(client, TYPED, "score_old"))

	testkit.write_file(client.directory, "player.odin", NEWER)
	testing.expect(t, is_offered_soon(client, "score_new"))
}

@(test)
completion_forgets_unsaved_text_of_a_closed_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client := start(t, true)
	defer testkit.stop_server(client)

	testkit.open_document(client, "player.odin", "package game\n\nscore_unsaved := 1\n")
	for _ in 0 ..< 3 {
		testing.expect(t, testkit.is_completion_offered(client, TYPED, "score_unsaved"))
	}

	testkit.close_document(client, "player.odin")
	testing.expect(t, testkit.is_completion_offered(client, TYPED, "score_old"))
}

when ODIN_OS == .Windows {
	@(private = "file")
	FOREIGN :: "linux"

	@(private = "file")
	FOREIGN_OS :: ".Linux"
} else {
	@(private = "file")
	FOREIGN :: "windows"

	@(private = "file")
	FOREIGN_OS :: ".Windows"
}

@(private = "file")
PLATFORMS :: "\n=== main_" + FOREIGN + ".odin\npackage game\n\nmain :: proc() {\n\ttool\n}\n=== tools/tools.odin\npackage tools\n\ntool_old :: proc() {}\n=== uses.odin\npackage game\n\nimport \"tools\"\n\nuse :: proc() {\n\ttools.tool_old()\n}\n"

@(test)
completion_in_a_file_of_another_platform_sees_what_changed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, problem := testkit.parse_project(PLATFORMS)
	testing.expect_value(t, problem, "")
	client := testkit.start_indexed_project(t, files)
	defer testkit.stop_server(client)
	typed := "=== main_" + FOREIGN + ".odin\npackage game\n\nmain :: proc() {\n\ttool<|>\n}\n"
	for _ in 0 ..< 3 {
		testing.expect(t, testkit.is_completion_offered(client, typed, "tools.tool_old"))
	}

	testkit.change_on_disk(client, "tools/tools.odin", "package tools\n\nwhen ODIN_OS != " + FOREIGN_OS + " {\n\ttool_old :: proc() {}\n}\n")
	testing.expect(t, !testkit.is_completion_offered(client, typed, "tools.tool_old"))
}
