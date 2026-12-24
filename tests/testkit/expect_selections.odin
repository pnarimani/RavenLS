package testkit

import "../../src/lsp"
import "../../src/text"
import "core:encoding/json"
import "core:strings"

expect_selections :: proc(target: Target, source: string, steps: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	client, code := session.client, session.main.source
	cursor, has_cursor := code.cursor.?
	if !has_cursor {
		report(t, loc, "the test's code has no cursor <|>")
		return
	}
	params := lsp.Selection_Range_Params {
		text_document = {uri_in(client, session.main.path)},
		positions     = {position_in(client, code.text, cursor)},
	}
	selections, answered := request_result(client, "textDocument/selectionRange", params, []json.Value, loc)
	if !answered {
		return
	}
	if len(selections) != 1 {
		report(t, loc, "one cursor got %d selections", len(selections))
		return
	}
	lines := text.line_starts(code.text)
	actual := make([dynamic]string)
	inner_start, inner_end := cursor, cursor
	for range in selection_steps(selections[0]) {
		start := text.offset_at(code.text, lines, range.start, client.encoding)
		end := text.offset_at(code.text, lines, range.end, client.encoding)
		if start > inner_start || end < inner_end || end - start == inner_end - inner_start && len(actual) > 0 {
			report(t, loc, "%q does not grow from %q", code.text[start:end], code.text[inner_start:inner_end])
		}
		inner_start, inner_end = start, end
		append(&actual, code.text[start:end])
	}
	expected := make([dynamic]string)
	append(&expected, ..steps)
	append(&expected, code.text)
	if separator := "\n---\n"; strings.join(expected[:], separator) != strings.join(actual[:], separator) {
		report(t, loc, "the selection grows differently at <|>.\n%s\n=== expected\n%s\n=== actual\n%s", render_markers(code), strings.join(expected[:], separator), strings.join(actual[:], separator))
	}
}

selection_steps :: proc(selection: json.Value) -> []lsp.Range {
	steps := make([dynamic]lsp.Range)
	current := selection
	for {
		object := current.(json.Object) or_break
		written, _ := json.unparse(object["range"])
		range: lsp.Range
		lsp.decode(written, &range)
		append(&steps, range)
		current = object["parent"]
	}
	return steps[:]
}
