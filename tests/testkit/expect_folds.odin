package testkit

import "../../src/lsp"
import "../../src/text"

expect_folds :: proc(target: Target, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	client := session.client
	params := lsp.Text_Document_Params{{uri_in(client, session.main.path)}}
	folds, answered := request_result(client, "textDocument/foldingRange", params, []lsp.Folding_Range, loc)
	if !answered {
		return
	}
	code := session.main.source
	lines := text.line_starts(code.text)
	ranges := make([]Marked_Range, len(folds))
	for fold, i in folds {
		_, start := text.line_span(code.text, lines, int(fold.start_line))
		_, end := text.line_span(code.text, lines, int(fold.end_line))
		if character, is_exact := fold.start_character.?; is_exact {
			start = text.offset_at(code.text, lines, {fold.start_line, character}, client.encoding)
		}
		if character, is_exact := fold.end_character.?; is_exact {
			end = text.offset_at(code.text, lines, {fold.end_line, character}, client.encoding)
		}
		ranges[i] = {
			label   = "fold",
			message = fold.kind,
			start   = start,
			end     = end,
		}
	}
	expected := render_markers(code)
	actual := render_markers({text = code.text, cursor = code.cursor, ranges = ranges})
	if expected != actual {
		report(t, loc, "other parts can be folded.\n--- expected\n%s\n--- actual\n%s", expected, actual)
	}
}
