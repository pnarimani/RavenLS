package integration_tests

import "../../src/lsp"
import "../../src/text"
import "../testkit"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

@(test)
only_imports_that_the_compiler_calls_unused_are_removed_from_real_libraries :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client, files := start_for_real_code(t)
	defer testkit.disconnect(client)
	complaints := make(map[string]string)
	for name in REAL_PACKAGES {
		directory, _ := os.join_path({ODIN_ROOT, name}, context.allocator)
		_, _, errors, _ := os.process_exec({command = {"odin", "check", directory, "-no-entry-point", "-vet-unused-imports"}}, context.allocator)
		complaints[directory] = string(errors)
	}
	for file in files {
		params := lsp.Code_Action_Params {
			text_document = {file.uri},
		}
		params.ctx.only = {lsp.SOURCE_REMOVE_UNUSED_IMPORTS}
		actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
		for action in actions {
			for edit in action.edit.(lsp.Workspace_Edit).changes[file.uri] {
				lines := strings.split_lines(file.code)
				for line in edit.range.start.line ..< edit.range.end.line {
					is_ignored_by_compiler := strings.contains(lines[line], `"base:intrinsics"`) || strings.contains(lines[line], `"base:builtin"`)
					if !strings.contains(lines[line], "import ") || is_ignored_by_compiler {
						continue
					}
					place := fmt.aprintf("%s(%d:", file.path, line + 1)
					testing.expectf(t, strings.contains(complaints[os.dir(file.path)], place), "%s) %s is not unused", place, lines[line])
				}
			}
		}
	}
}

@(test)
organizing_real_libraries_keeps_every_import_and_is_stable :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client, files := start_for_real_code(t)
	defer testkit.disconnect(client)
	changed := 0
	for file, i in files {
		once, has_changed := organize(client, fmt.aprintf("organized_%d.odin", i), file.code)
		if !has_changed {
			continue
		}
		changed += 1
		twice, changes_again := organize(client, fmt.aprintf("again_%d.odin", i), once)
		testing.expectf(t, !changes_again, "%s changes again:\n%s", file.path, twice)
		testing.expectf(t, slice.equal(sorted_lines(file.code), sorted_lines(once)), "%s loses code", file.path)
	}
	testing.expectf(t, changed > 10, "only %d files were organized", changed)
}

@(private = "file")
organize :: proc(client: ^testkit.Client, name, code: string) -> (organized: string, has_changed: bool) {
	testkit.open_document(client, name, code)
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, name)},
	}
	params.ctx.only = {lsp.SOURCE_ORGANIZE_IMPORTS}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	if len(actions) == 0 {
		return code, false
	}
	edits := actions[0].edit.(lsp.Workspace_Edit).changes[params.text_document.uri]
	return text.apply_edits(code, edits, client.encoding)
}

@(private = "file")
sorted_lines :: proc(code: string) -> []string {
	lines := make([dynamic]string)
	for line in strings.split_lines(code) {
		if strings.trim_space(line) != "" {
			append(&lines, line)
		}
	}
	slice.sort(lines[:])
	return lines[:]
}

@(test)
a_missing_import_is_found_in_real_collections :: proc(t: ^testing.T) {
	client := start_indexed_server(t, "package start\n", odin_root = ODIN_ROOT)
	defer testkit.disconnect(client)
	expect_quick_fix(client, "Import \"core:encoding/json\"", `
=== other.odin
 package game
 
+import "core:encoding/json"
 import "core:fmt"
 
 main :: proc() { json.un<|>marshal(nil, nil) }
`)
}
