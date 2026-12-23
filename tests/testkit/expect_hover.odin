package testkit

import "../../src/lsp"
import "core:strings"

expect_hover :: proc(target: Target, source: string, expected: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	cursor, has_cursor := session.main.source.cursor.?
	if !has_cursor {
		report(t, loc, "the test's code has no cursor <|>")
		return
	}
	params := lsp.Text_Document_Position_Params {
		text_document = {uri_in(session.client, session.main.path)},
		position      = position_in(session.client, session.main.source.text, cursor),
	}
	answer, answered := request_result(session.client, "textDocument/hover", params, Maybe(lsp.Hover), loc)
	if !answered {
		return
	}
	hover := answer.? or_else {}
	if !strings.contains(hover.contents.value, strings.trim(expected, "\n")) {
		report(t, loc, "wrong hover at <|>.\n%s\n--- expected\n%s\n--- actual\n%s", render_project(session.files), expected, hover.contents.value)
	}
}
