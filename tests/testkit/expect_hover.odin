package testkit

import "../../src/lsp"
import "base:runtime"
import "core:strings"

expect_hover :: proc(target: Target, source: string, expected: string, loc := #caller_location) {
	wanted := strings.trim(expected, "\n")
	if wanted == "" {
		report(tester_of(target), loc, "say what the hover contains, or use expect_no_hover")
		return
	}
	check_hover(target, source, wanted, loc)
}

expect_no_hover :: proc(target: Target, source: string, loc := #caller_location) {
	check_hover(target, source, "", loc)
}

@(private = "file")
check_hover :: proc(target: Target, source, expected: string, loc: runtime.Source_Code_Location) {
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
	actual := hover.contents.value
	if expected == "" && actual != "" || !strings.contains(actual, expected) {
		report(t, loc, "wrong hover at <|>.\n%s\n--- expected\n%s\n--- actual\n%s", render_project(session.files), expected, actual)
	}
}
