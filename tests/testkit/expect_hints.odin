package testkit

import "../../src/lsp"
import "../../src/text"
import "core:slice"
import "core:strings"
import "core:testing"

HINT_OPEN :: "«"
HINT_CLOSE :: "»"

expect_hints :: proc(target: Target, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, without_hints(source), loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	code := session.main.source
	hints, answered := hints_in(session.client, session.main.path, code.text, loc)
	if !answered {
		return
	}
	lines := text.line_starts(code.text)
	output := strings.builder_make()
	written := 0
	for hint in hints {
		at := text.offset_at(code.text, lines, hint.position, session.client.encoding)
		strings.write_string(&output, code.text[written:at])
		strings.write_string(&output, HINT_OPEN)
		for part in hint.label {
			strings.write_string(&output, part.value)
		}
		strings.write_string(&output, HINT_CLOSE)
		written = at
	}
	strings.write_string(&output, code.text[written:])
	expected, problem := parse_project(source, TOKEN_LABELS)
	if problem != "" {
		report(t, loc, "the test's code is malformed: %s", problem)
		return
	}
	actual := strings.to_string(output)
	wanted := main_file(expected).source.text
	if actual != wanted {
		report(t, loc, "wrong hints.\n--- expected\n%s\n--- actual\n%s", wanted, actual)
	}
}

expect_accepted_hints :: proc(t: ^testing.T, diff: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	change, is_parsed := parse_change_or_report(t, diff, loc)
	if !is_parsed {
		return
	}
	session, ok := begin_session(t, change.before, loc)
	defer end_session(session)
	if !ok {
		return
	}
	code := session.main.source.text
	hints, answered := hints_in(session.client, session.main.path, code, loc)
	if !answered {
		return
	}
	edits := make([dynamic]text.Edit)
	for hint in hints {
		for edit in hint.text_edits {
			if !slice.contains(edits[:], edit) {
				append(&edits, edit)
			}
		}
	}
	result, applied := text.apply_edits(code, edits[:], session.client.encoding)
	wanted := main_file(change.after).source.text
	if !applied || result != wanted {
		report(t, loc, "accepting the hints gives other code.\n--- expected\n%s\n--- actual\n%s", wanted, result)
	}
}

expect_hint_detail :: proc(t: ^testing.T, source, label, tooltip: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	session, ok := begin_session(t, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	hints, answered := hints_in(session.client, session.main.path, session.main.source.text, loc)
	if !answered {
		return
	}
	if len(hints) != 1 {
		report(t, loc, "expected one hint, got %d", len(hints))
		return
	}
	shown := strings.builder_make()
	for part in hints[0].label {
		strings.write_string(&shown, part.value)
	}
	if strings.to_string(shown) != label || hints[0].tooltip != tooltip {
		report(t, loc, "wrong hint: label %q and tooltip %q", strings.to_string(shown), hints[0].tooltip)
	}
}

expect_hint_target :: proc(t: ^testing.T, source, part: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	session, ok := begin_session(t, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	code := session.main.source
	hints, answered := hints_in(session.client, session.main.path, code.text, loc)
	if !answered {
		return
	}
	lines := text.line_starts(code.text)
	for hint in hints {
		for found in hint.label {
			if found.value != part {
				continue
			}
			location, is_linked := found.location.?
			if !is_linked {
				report(t, loc, "the hint %q leads nowhere", part)
				return
			}
			start := text.offset_at(code.text, lines, location.range.start, session.client.encoding)
			end := text.offset_at(code.text, lines, location.range.end, session.client.encoding)
			if len(code.ranges) == 0 || start != code.ranges[0].start || end != code.ranges[0].end {
				report(t, loc, "the hint %q leads to %v", part, location.range)
			}
			return
		}
	}
	report(t, loc, "no hint shows %q", part)
}

expect_hint_style :: proc(t: ^testing.T, source: string, kind: Maybe(lsp.Inlay_Hint_Kind), pads_left, pads_right: bool, loc := #caller_location) {
	context.allocator = context.temp_allocator
	session, ok := begin_session(t, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	hints, answered := hints_in(session.client, session.main.path, session.main.source.text, loc)
	if !answered {
		return
	}
	if len(hints) != 1 {
		report(t, loc, "expected one hint, got %d", len(hints))
		return
	}
	hint := hints[0]
	if hint.kind != kind || (hint.padding_left == true) != pads_left || (hint.padding_right == true) != pads_right {
		report(t, loc, "wrong style: kind %v, padding %v and %v", hint.kind, hint.padding_left, hint.padding_right)
	}
}

hints_in :: proc(client: ^Client, path, code: string, loc := #caller_location) -> (hints: []lsp.Inlay_Hint, ok: bool) {
	params := lsp.Inlay_Hint_Params {
		text_document = {uri_in(client, path)},
		range         = {{0, 0}, position_in(client, code, len(code))},
	}
	return request_result(client, "textDocument/inlayHint", params, []lsp.Inlay_Hint, loc)
}

@(private = "file")
without_hints :: proc(source: string) -> string {
	output := strings.builder_make()
	rest := source
	for {
		open := strings.index(rest, HINT_OPEN)
		if open < 0 {
			break
		}
		close := strings.index(rest[open:], HINT_CLOSE)
		if close < 0 {
			break
		}
		strings.write_string(&output, rest[:open])
		rest = rest[open + close + len(HINT_CLOSE):]
	}
	strings.write_string(&output, rest)
	return strings.to_string(output)
}
