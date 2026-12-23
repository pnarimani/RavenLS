package testkit

import "../../src/lsp"
import "../../src/text"
import "core:slice"

expect_highlights :: proc(target: Target, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	code := session.main.source
	cursor, has_cursor := code.cursor.?
	if !has_cursor {
		report(t, loc, "the test's code has no cursor <|>")
		return
	}
	params := lsp.Text_Document_Position_Params {
		text_document = {uri_in(session.client, session.main.path)},
		position      = position_in(session.client, code.text, cursor),
	}
	highlights, answered := request_result(session.client, "textDocument/documentHighlight", params, []lsp.Document_Highlight, loc)
	if !answered {
		return
	}
	lines := text.line_starts(code.text)
	actual := code
	actual.ranges = make([]Marked_Range, len(highlights))
	for highlight, i in highlights {
		actual.ranges[i] = {
			label = "write" if highlight.kind == .Write else "read" if highlight.kind == .Read else "text",
			start = text.offset_at(code.text, lines, highlight.range.start, session.client.encoding),
			end   = text.offset_at(code.text, lines, highlight.range.end, session.client.encoding),
		}
	}
	slice.sort_by(actual.ranges, proc(a, b: Marked_Range) -> bool {
		return a.start < b.start
	})
	expected_text, actual_text := render_markers(code), render_markers(actual)
	if expected_text != actual_text {
		report(t, loc, "wrong highlights.\n--- expected\n%s\n--- actual\n%s", expected_text, actual_text)
	}
}
