package integration_tests

import "../../src/lsp"
import "../../src/text"
import "../../src/workspace"
import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
every_import_in_real_libraries_links_to_an_existing_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	client, files := start_for_real_code(t)
	defer testkit.disconnect(client)
	total := 0
	for file in files {
		links, _ := testkit.request_result(client, "textDocument/documentLink", lsp.Text_Document_Params{{file.uri}}, []lsp.Document_Link)
		lines := text.line_starts(file.code)
		linked := make(map[int]bool)
		for link in links {
			path, _ := workspace.path_from_uri(link.target)
			testing.expectf(t, os.exists(path), "%s links to %s", file.path, path)
			linked[int(link.range.start.line)] = true
			start := text.offset_at(file.code, lines, link.range.start, .Utf8)
			testing.expect(t, file.code[start - 1] == '"')
		}
		for line, i in strings.split_lines(file.code) {
			if strings.has_prefix(line, "import ") {
				testing.expectf(t, linked[i], "%s:%d has no link: %s", file.path, i + 1, line)
				total += 1
			}
		}
	}
	testing.expectf(t, total > 200, "only %d imports were checked", total)
}
