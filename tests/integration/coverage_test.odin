package integration_tests

import "../../src/lsp"
import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"

@(private = "file")
reference_at :: proc(client: ^testkit.Client, path, code, word: string) -> lsp.Reference_Params {
	return {text_document = {testkit.uri_in(client, path)}, position = testkit.position_in(client, code, strings.index(code, word))}
}

@(test)
a_folder_first_seen_by_a_request_is_renamed_in_too :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nimport \"newpkg\"\n\nuse :: proc() {\n\tnewpkg.run()\n}\n"
	shapes := "package shapes\n\narea :: proc() -> int { return 1 }\n"
	client := testkit.start_indexed_server(t, fmt.tprintf("=== main.odin\n%s=== shapes/s.odin\n%s=== other/o.odin\npackage other\n\nimport \"../shapes\"\n\nx :: proc() {{\n\t_ = shapes.area()\n}}\n", code, shapes))
	defer testkit.disconnect(client)
	testkit.write_file(client.directory, "newpkg/n.odin", "package newpkg\n\nimport \"../shapes\"\n\nrun :: proc() {\n\t_ = shapes.area()\n}\n")
	time.sleep(300 * time.Millisecond)
	testkit.open_document(client, "main.odin", code)
	testkit.open_document(client, "shapes/s.odin", shapes)
	hover := reference_at(client, "main.odin", code, "run()")
	id := testkit.send_request(client, "textDocument/hover", lsp.Text_Document_Position_Params{hover.text_document, hover.position})
	testkit.wait_for_answer(client, id)
	time.sleep(1 * time.Second)
	testkit.wait_for_index(client)
	at := reference_at(client, "shapes/s.odin", shapes, "area")
	renamed, _ := testkit.request_result(client, "textDocument/rename", lsp.Rename_Params{at.text_document, at.position, "surface"}, lsp.Workspace_Edit)
	testing.expectf(t, max(len(renamed.changes), len(renamed.document_changes)) == 3, "rename changed only %v", renamed)
}

@(test)
a_rename_is_answered_while_other_files_keep_changing :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\nhealth := 10\n"
	project := strings.builder_make()
	fmt.sbprintf(&project, "=== main.odin\n%s", code)
	for i in 0 ..< 1000 {
		fmt.sbprintf(&project, "=== d%d/f.odin\npackage d\n", i)
	}
	client := testkit.start_indexed_server(t, strings.to_string(project))
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", code)
	at := reference_at(client, "main.odin", code, "health")
	started := time.tick_now()
	_, _ = testkit.request_result(client, "textDocument/rename", lsp.Rename_Params{at.text_document, at.position, "life"}, lsp.Workspace_Edit)
	id := testkit.send_request(client, "textDocument/rename", lsp.Rename_Params{at.text_document, at.position, "life"})
	started = time.tick_now()
	for i := 0; time.tick_since(started) < 10 * time.Second; i += 1 {
		uri := testkit.uri_in(client, fmt.tprintf("obj_%d.o", i))
		testkit.notify(client, "workspace/didChangeWatchedFiles", lsp.Did_Change_Watched_Files_Params{{{uri, .Created}}})
		if _, answered := testkit.wait_for_answer(client, id, 5 * time.Millisecond); answered {
			return
		}
	}
	testing.expect(t, false, "rename was not answered in 10 s while build output kept arriving")
}
