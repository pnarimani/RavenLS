package integration_tests

import "../../src/lsp"
import "../../src/text"
import "../testkit"
import "core:encoding/json"
import "core:testing"

@(test)
selections_in_real_libraries_always_grow_around_the_cursor :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client, files := start_for_real_code(t)
	defer testkit.disconnect(client)
	CURSORS :: 40
	for file in files {
		lines := text.line_starts(file.code)
		offsets: [CURSORS]int
		positions: [CURSORS]lsp.Position
		for &offset, i in offsets {
			offset = len(file.code) * i / (CURSORS - 1)
			positions[i] = text.position_at(file.code, lines, offset, .Utf8)
			offset = text.offset_at(file.code, lines, positions[i], .Utf8)
		}
		selections, _ := testkit.request_result(client, "textDocument/selectionRange", lsp.Selection_Range_Params{{file.uri}, positions[:]}, []json.Value)
		if !testing.expect_value(t, len(selections), CURSORS) {
			continue
		}
		for selection, i in selections {
			start, end := offsets[i], offsets[i]
			for range, step in testkit.selection_steps(selection) {
				outer_start, outer_end := text.offset_at(file.code, lines, range.start, .Utf8), text.offset_at(file.code, lines, range.end, .Utf8)
				is_growing := outer_start <= start && end <= outer_end && (step == 0 || outer_end - outer_start > end - start)
				testing.expectf(t, is_growing, "%s: %q does not grow", file.path, file.code[start:end])
				start, end = outer_start, outer_end
			}
			testing.expectf(t, start == 0 && end == len(file.code), "%s: the last step is not the file", file.path)
		}
	}
}
