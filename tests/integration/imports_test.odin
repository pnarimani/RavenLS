package integration_tests

import "../../src/lsp"
import "../testkit"
import "core:fmt"
import "core:os"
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
