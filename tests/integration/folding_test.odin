package integration_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"

@(test)
folds_of_real_libraries_are_nested_and_keep_the_closing_line :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client, files := start_for_real_code(t)
	defer testkit.disconnect(client)
	total := 0
	for file in files {
		folds, _ := testkit.request_result(client, "textDocument/foldingRange", lsp.Text_Document_Params{{file.uri}}, []lsp.Folding_Range)
		lines := strings.split_lines(file.code)
		open := make([dynamic]u32)
		for fold in folds {
			for len(open) > 0 && open[len(open) - 1] < fold.start_line {
				pop(&open)
			}
			testing.expectf(t, fold.start_line < fold.end_line && int(fold.end_line) < len(lines), "%s:%d folds nothing", file.path, fold.start_line + 1)
			testing.expectf(t, len(open) == 0 || fold.end_line <= open[len(open) - 1], "%s:%d leaves its parent", file.path, fold.start_line + 1)
			append(&open, fold.end_line)
		}
		total += len(folds)
		procedures := 0
		for line, i in lines {
			if !strings.has_suffix(line, "{") || !strings.contains(line, " :: proc(") || strings.has_prefix(line, "\t") || strings.has_prefix(line, " ") || i + 1 < len(lines) && strings.has_prefix(lines[i + 1], "}") {
				continue
			}
			procedures += 1
			is_folded := strings.has_prefix(line, "//")
			for fold in folds {
				is_folded ||= fold.kind == lsp.FOLD_COMMENT && int(fold.start_line) < i && i <= int(fold.end_line)
				is_folded ||= int(fold.start_line) == i && strings.has_prefix(lines[fold.end_line + 1], "}")
			}
			testing.expectf(t, is_folded, "%s:%d does not fold", file.path, i + 1)
		}
	}
	testing.expectf(t, total > 5_000, "only %d folds were found", total)
}
