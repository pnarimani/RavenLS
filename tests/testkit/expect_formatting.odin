package testkit

import "../../src/lsp"
import "../../src/text"
import "base:runtime"
import "core:strings"

@(private = "file")
EDITOR_OPTIONS :: lsp.Formatting_Options {
	tab_size      = 4,
	insert_spaces = true,
}

expect_formatting :: proc(target: Target, diff: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	change, is_valid := parse_change_or_report(tester_of(target), diff, loc)
	if !is_valid {
		return
	}
	session, ok := begin_session(target, change.before, loc)
	defer end_session(session)
	if !ok {
		return
	}
	edits, answered := request_formatting(&session, loc)
	if !answered {
		return
	}
	result := make(map[string]string)
	if !apply_formatting(&session, &result, edits, loc) {
		return
	}
	compare_with_change(&session, change, result, loc)
	if _, _, has_selection := selection_in(session.main.source); !has_selection {
		expect_nothing_left_to_format(&session, result[session.main.path], loc)
	}
}

expect_formatting_after_typing :: proc(target: Target, typed: string, diff: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	change, is_valid := parse_change_or_report(tester_of(target), diff, loc)
	if !is_valid {
		return
	}
	session, ok := begin_session(target, change.before, loc)
	defer end_session(session)
	if !ok {
		return
	}
	source := session.main.source
	cursor, has_cursor := source.cursor.?
	if !has_cursor || !strings.has_suffix(strings.trim_right(source.text[:cursor], " \t"), strings.trim_right(typed, " \t")) {
		report(session.client.t, loc, "the test's code needs a cursor <|> behind the typed text %q", typed)
		return
	}
	params := lsp.Document_On_Type_Formatting_Params {
		text_document = {uri_in(session.client, session.main.path)},
		position      = position_in(session.client, source.text, cursor),
		character     = typed,
		options       = EDITOR_OPTIONS,
	}
	edits, answered := request_result(session.client, "textDocument/onTypeFormatting", params, []lsp.Text_Edit, loc)
	result := make(map[string]string)
	if answered && apply_formatting(&session, &result, edits, loc) {
		compare_with_change(&session, change, result, loc)
	}
}

expect_no_formatting :: proc(target: Target, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	files := parse_or_report(tester_of(target), source, loc)
	session, ok := begin_session(target, files, loc)
	defer end_session(session)
	if !ok {
		return
	}
	edits, _ := request_formatting(&session, loc)
	result := make(map[string]string)
	if apply_formatting(&session, &result, edits, loc) {
		compare_with_change(&session, {files, files}, result, loc)
	}
}

formatted :: proc(client: ^Client, path: string, loc := #caller_location) -> string {
	context.allocator = context.temp_allocator
	main := Project_File{path, {text = code_at(client, path)}}
	session := Session{client = client, main = &main}
	result := make(map[string]string)
	if edits, answered := request_formatting(&session, loc); answered {
		apply_formatting(&session, &result, edits, loc)
	}
	return result[path]
}

@(private = "file")
request_formatting :: proc(session: ^Session, loc: runtime.Source_Code_Location) -> (edits: []lsp.Text_Edit, ok: bool) {
	document := lsp.Text_Document_Identifier{uri_in(session.client, session.main.path)}
	if start, end, has_selection := selection_in(session.main.source); has_selection {
		code := session.main.source.text
		range := lsp.Range{position_in(session.client, code, start), position_in(session.client, code, end)}
		params := lsp.Document_Range_Formatting_Params{document, range, EDITOR_OPTIONS}
		return request_result(session.client, "textDocument/rangeFormatting", params, []lsp.Text_Edit, loc)
	}
	return request_result(session.client, "textDocument/formatting", lsp.Document_Formatting_Params{document, EDITOR_OPTIONS}, []lsp.Text_Edit, loc)
}

@(private = "file")
apply_formatting :: proc(session: ^Session, result: ^map[string]string, edits: []lsp.Text_Edit, loc: runtime.Source_Code_Location) -> bool {
	code := code_at(session.client, session.main.path)
	lines := text.line_starts(code)
	for edit in edits {
		start := text.offset_at(code, lines, edit.range.start, session.client.encoding)
		end := text.offset_at(code, lines, edit.range.end, session.client.encoding)
		if !is_minimal(code[start:end], edit.new_text) {
			report(session.client.t, loc, "the edit replaces more than it changes: %q becomes %q", code[start:end], edit.new_text)
			return false
		}
	}
	return apply_or_report(session, result, session.main.path, edits, loc)
}

@(private)
is_minimal :: proc(old_text, new_text: string) -> bool {
	if old_text == "" || new_text == "" {
		return old_text != new_text
	}
	return old_text[0] != new_text[0] && old_text[len(old_text) - 1] != new_text[len(new_text) - 1]
}

@(private = "file")
expect_nothing_left_to_format :: proc(session: ^Session, formatted: string, loc: runtime.Source_Code_Location) {
	change_document(session.client, session.main.path, formatted)
	edits, answered := request_formatting(session, loc)
	if answered && len(edits) > 0 {
		again, _ := text.apply_edits(formatted, edits, session.client.encoding)
		before := []Project_File{{session.main.path, {text = formatted}}}
		after := []Project_File{{session.main.path, {text = again}}}
		report(session.client.t, loc, "formatting twice changes the code again:\n%s", render_diff(before, after))
	}
}
