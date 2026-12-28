package integration_tests

import "../../src/lsp"
import "../semantics"
import "../testkit"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
Recorded_Renames :: struct {
	package_name: string,
	stride:       int,
	refused:      int,
	refused_back: int,
}

@(private = "file", rodata)
RECORDED := []Recorded_Renames {
	{"core:encoding/csv", 10, 1, 1},
	{"core:encoding/json", 80, 1, 2},
	{"core:text/regex", 60, 1, 1},
}

@(test)
renamed_packages_compile_and_can_be_renamed_back :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for recorded in RECORDED {
		folder, _ := strings.replace(recorded.package_name, ":", "/", 1)
		directory := testkit.path_in(ODIN_ROOT, folder)
		if !testing.expectf(t, os.is_directory(directory), "%s does not exist", directory) {
			continue
		}
		report := semantics.rename_and_back(t, {directory}, recorded.stride)
		for problem in report.problems {
			testing.expectf(t, false, "%s: %s", recorded.package_name, problem)
		}
		testing.expectf(t, report.renamed > 0 && report.names == report.renamed + total_of(report.refused), "%s: %d names, %d renamed", recorded.package_name, report.names, report.renamed)
		testing.expectf(t, total_of(report.refused) <= recorded.refused, "%s: %d renames refused, %d are recorded: %v", recorded.package_name, total_of(report.refused), recorded.refused, report.refused)
		testing.expectf(t, total_of(report.refused_back) <= recorded.refused_back, "%s: %d names could not be renamed back, %d are recorded: %v", recorded.package_name, total_of(report.refused_back), recorded.refused_back, report.refused_back)
	}
}

@(private = "file")
Taken_Names :: struct {
	package_name: string,
	stride:       int,
	renamed:      int,
}

@(private = "file", rodata)
TAKEN := []Taken_Names {
	{"core:encoding/csv", 6, 5},
	{"core:text/regex", 40, 5},
	{"core:thread", 20, 5},
}

@(test)
names_that_are_taken_are_refused_or_keep_every_meaning :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for recorded in TAKEN {
		folder, _ := strings.replace(recorded.package_name, ":", "/", 1)
		report := semantics.rename_to_taken_names(t, testkit.path_in(ODIN_ROOT, folder), recorded.stride)
		for problem in report.problems {
			testing.expectf(t, false, "%s: %s", recorded.package_name, problem)
		}
		testing.expectf(t, report.renamed >= recorded.renamed && report.checks > report.renamed, "%s: only %d of %d names are renamed, with %d checks: %v", recorded.package_name, report.renamed, report.names, report.checks, report.refused)
	}
}

@(test)
a_rename_includes_what_was_written_to_a_closed_file_unnoticed :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for is_read_before in ([]bool{false, true}) {
		rename_past_an_unnoticed_rewrite(t, is_read_before)
	}
}

@(private = "file")
rename_past_an_unnoticed_rewrite :: proc(t: ^testing.T, is_read_before: bool) {
	files, _ := testkit.parse_project("=== main.odin\npackage game\n\nhealth := 10\n=== other.odin\npackage game\n\nheal :: proc() {\n\thealth += 1\n}\n")
	options := testkit.with_index(testkit.default_options())
	options.odin_root = testkit.fixture_root()
	options.watches_files = true
	client := testkit.connect_in_process(t, files, options)
	defer testkit.disconnect(client)
	other := testkit.path_in(client.directory, "other.odin")
	long_ago := time.time_add(time.now(), -time.Hour)
	testing.expect_value(t, os.change_times(other, long_ago, long_ago), nil)
	testkit.initialize(client, options)
	testkit.wait_for_index(client)
	main := files[0]
	testkit.open_document(client, main.path, main.source.text)
	params := lsp.Rename_Params {
		text_document = {testkit.uri_in(client, main.path)},
		position      = testkit.position_in(client, main.source.text, strings.index(main.source.text, "health")),
		new_name      = "life",
	}
	if is_read_before {
		found, _ := testkit.request_result(client, "textDocument/references", lsp.Reference_Params{text_document = params.text_document, position = params.position, ctx = {include_declaration = true}}, []lsp.Location)
		testing.expect_value(t, len(found), 2)
	}

	testkit.write_file(client.directory, "other.odin", "package game\n\nheal :: proc() {\n\tamount := health\n\thealth += amount\n}\n")
	renamed, answered := testkit.request_result(client, "textDocument/rename", params, lsp.Workspace_Edit)

	changed := renamed.changes[testkit.uri_in(client, "other.odin")]
	for document in renamed.document_changes {
		if document.text_document.uri == testkit.uri_in(client, "other.odin") {
			changed = document.edits
		}
	}
	testing.expectf(t, answered && len(changed) == 2, "read before: %v, got %v", is_read_before, renamed)
}

@(private = "file")
total_of :: proc(refused: map[string]int) -> (total: int) {
	for _, count in refused {
		total += count
	}
	return
}

@(test)
a_rename_right_after_many_files_gain_a_usage_changes_them_all :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	USERS :: 200
	project := strings.builder_make()
	strings.write_string(&project, "=== main.odin\npackage game\n\nhealth := 10\n")
	for i in 0 ..< USERS {
		fmt.sbprintf(&project, "=== user_%d.odin\npackage game\n", i)
	}
	files, _ := testkit.parse_project(strings.to_string(project))
	options := testkit.with_index(testkit.default_options())
	options.odin_root = testkit.fixture_root()
	client := testkit.connect_in_process(t, files, options)
	defer testkit.disconnect(client)
	testkit.initialize(client, options)
	testkit.wait_for_index(client)
	main := files[0]
	testkit.open_document(client, main.path, main.source.text)
	events := make([]lsp.File_Event, USERS)
	for i in 0 ..< USERS {
		path := fmt.tprintf("user_%d.odin", i)
		testkit.write_file(client.directory, path, fmt.tprintf("package game\n\nheal_%d :: proc() {{\n\thealth += 1\n}}\n", i))
		events[i] = {testkit.uri_in(client, path), .Changed}
	}
	testkit.notify(client, "workspace/didChangeWatchedFiles", lsp.Did_Change_Watched_Files_Params{events})

	renamed, _ := testkit.request_result(client, "textDocument/rename", lsp.Rename_Params {
		text_document = {testkit.uri_in(client, main.path)},
		position      = testkit.position_in(client, main.source.text, strings.index(main.source.text, "health")),
		new_name      = "life",
	}, lsp.Workspace_Edit)

	testing.expect_value(t, max(len(renamed.changes), len(renamed.document_changes)), USERS + 1)
}
