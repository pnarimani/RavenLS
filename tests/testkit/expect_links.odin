package testkit

import "../../src/lsp"
import "../../src/text"
import "../../src/workspace"
import "core:strings"

expect_links :: proc(target: Target, source: string, settings := "", is_open := true, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	options := default_options()
	options.odin_root = fixture_root()
	options.settings = settings
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc, options, is_open)
	defer end_session(session)
	if !ok {
		return
	}
	client, code := session.client, session.main.source
	params := lsp.Text_Document_Params{{uri_in(client, session.main.path)}}
	links, answered := request_result(client, "textDocument/documentLink", params, []lsp.Document_Link, loc)
	if !answered {
		return
	}
	lines := text.line_starts(code.text)
	ranges := make([]Marked_Range, len(links))
	libraries := slashed(workspace.canonical_path(fixture_root(), context.temp_allocator), context.temp_allocator)
	for link, i in links {
		path := document_path(client, link.target)
		if strings.has_prefix(path, libraries) {
			path = strings.concatenate({"odin", path[len(libraries):]})
		}
		ranges[i] = {
			label   = "link",
			message = path,
			start   = text.offset_at(code.text, lines, link.range.start, client.encoding),
			end     = text.offset_at(code.text, lines, link.range.end, client.encoding),
		}
	}
	expected := render_markers(code)
	actual := render_markers({text = code.text, cursor = code.cursor, ranges = ranges})
	if expected != actual {
		report(t, loc, "other links were found.\n--- expected\n%s\n--- actual\n%s", expected, actual)
	}
}
