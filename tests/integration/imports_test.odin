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
		complaints[directory], _ = testkit.run({"odin", "check", directory, "-no-entry-point", "-vet-unused-imports"})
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

	for file, i in files {
		control, was_added := strings.replace(file.code, "\nimport ", "\nimport unused_control \"core:strconv\"\nimport ", 1)
		if !was_added || strings.contains(file.code, "core:strconv") {
			continue
		}
		name := fmt.aprintf("control_%d.odin", i)
		testkit.open_document(client, name, control)
		params := lsp.Code_Action_Params {
			text_document = {testkit.uri_in(client, name)},
		}
		params.ctx.only = {lsp.SOURCE_REMOVE_UNUSED_IMPORTS}
		actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
		if !testing.expectf(t, len(actions) == 1, "nothing removes the unused import added to %s", file.path) {
			return
		}
		cleaned, _ := text.apply_edits(control, actions[0].edit.(lsp.Workspace_Edit).changes[params.text_document.uri], client.encoding)
		testing.expectf(t, !strings.contains(cleaned, "unused_control"), "the unused import stays in %s", file.path)
		return
	}
	testing.expect(t, false, "no real file has an import to add an unused one beside")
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
