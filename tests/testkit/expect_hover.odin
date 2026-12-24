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

expect_no_hover_text :: proc(target: Target, source: string, unwanted: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	actual, _, answered := request_hover(target, source, loc)
	if answered && (actual == "" || strings.contains(actual, unwanted)) {
		report(tester_of(target), loc, "the hover must exist without %q:\n%s", unwanted, actual)
	}
}

@(private = "file")
check_hover :: proc(target: Target, source, expected: string, loc: runtime.Source_Code_Location) {
	context.allocator = context.temp_allocator
	actual, shown, answered := request_hover(target, source, loc)
	if answered && (expected == "" && actual != "" || !strings.contains(actual, expected)) {
		report(tester_of(target), loc, "wrong hover at <|>.\n%s\n--- expected\n%s\n--- actual\n%s", shown, expected, actual)
	}
}

@(private = "file")
request_hover :: proc(target: Target, source: string, loc: runtime.Source_Code_Location) -> (hover, shown: string, ok: bool) {
	t := tester_of(target)
	session, is_open := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !is_open {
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
	found := answer.? or_else {}
	return strings.clone(found.contents.value), render_project(session.files), answered
}
