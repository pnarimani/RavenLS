package testkit

import "../../src/lsp"
import "../../src/text"
import "base:runtime"
import "core:slice"
import "core:strings"

expect_completions :: proc(target: Target, source: string, includes: []string = nil, excludes: []string = nil, loc := #caller_location) {
	if len(includes) == 0 && len(excludes) == 0 {
		report(tester_of(target), loc, "say what is included or excluded, or use expect_no_completions")
		return
	}
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	items, answered := request_completions(&session, loc)
	if !answered {
		return
	}
	labels := labels_of(items)
	missing := make([dynamic]string)
	for name in includes {
		if !slice.contains(labels, name) {
			append(&missing, name)
		}
	}
	unwanted := make([dynamic]string)
	for name in excludes {
		if slice.contains(labels, name) {
			append(&unwanted, name)
		}
	}
	if len(missing) > 0 || len(unwanted) > 0 {
		report(t, loc, "wrong completions at <|>.\n%s\nmissing: %v\nunwanted: %v\noffered: %s", render_project(session.files), missing, unwanted, summarize(labels))
	}
}

expect_no_completions :: proc(target: Target, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	items, answered := request_completions(&session, loc)
	if answered && len(items) > 0 {
		report(t, loc, "nothing should be offered at <|>.\n%s\noffered: %s", render_project(session.files), summarize(labels_of(items)))
	}
}

expect_completion_edit :: proc(target: Target, accept: string, diff: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	change, is_valid := parse_change_or_report(t, diff, loc)
	if !is_valid {
		return
	}
	session, ok := begin_session(target, change.before, loc)
	defer end_session(session)
	if !ok {
		return
	}
	items, answered := request_completions(&session, loc)
	if !answered {
		return
	}
	index, is_offered := slice.linear_search(labels_of(items), accept)
	if !is_offered {
		report(t, loc, "%q is not offered at <|>.\n%s\noffered: %s", accept, render_project(session.files), summarize(labels_of(items)))
		return
	}
	item := items[index]
	if provider, _ := session.client.capabilities.completion_provider.?; provider.resolve_provider {
		item = request_result(session.client, "completionItem/resolve", item, lsp.Completion_Item, loc) or_else item
	}

	code, cursor := session.main.source.text, session.main.source.cursor.?
	edits := slice.to_dynamic(item.additional_text_edits)
	if edit, has_edit := item.text_edit.?; has_edit {
		append(&edits, edit)
	} else {
		start := cursor
		for start > 0 && is_word_character(code[start - 1]) {
			start -= 1
		}
		inserted := item.insert_text if item.insert_text != "" else item.label
		append(&edits, lsp.Text_Edit{text.range_at(code, text.line_starts(code), start, cursor, session.client.encoding), inserted})
	}
	result := make(map[string]string)
	if apply_or_report(&session, &result, session.main.path, edits[:], loc) {
		compare_with_change(&session, change, result, loc)
	}
}

@(private = "file")
request_completions :: proc(session: ^Session, loc: runtime.Source_Code_Location) -> (items: []lsp.Completion_Item, ok: bool) {
	cursor, has_cursor := session.main.source.cursor.?
	if !has_cursor {
		report(session.client.t, loc, "the test's code has no cursor <|>")
		return
	}
	params := lsp.Completion_Params {
		text_document = {uri_in(session.client, session.main.path)},
		position      = position_in(session.client, session.main.source.text, cursor),
	}
	params.ctx.trigger_kind = .Invoked
	list := request_result(session.client, "textDocument/completion", params, lsp.Completion_List, loc) or_return
	slice.stable_sort_by(list.items, proc(a, b: lsp.Completion_Item) -> bool {
		a_key := a.sort_text if a.sort_text != "" else a.label
		b_key := b.sort_text if b.sort_text != "" else b.label
		return a_key < b_key
	})
	return list.items, true
}

@(private = "file")
labels_of :: proc(items: []lsp.Completion_Item) -> []string {
	labels := make([]string, len(items))
	for item, i in items {
		labels[i] = item.label
	}
	return labels
}

@(private = "file")
summarize :: proc(names: []string) -> string {
	SHOWN :: 40
	if len(names) == 0 {
		return "nothing"
	}
	shown := strings.join(names[:min(len(names), SHOWN)], ", ")
	return shown if len(names) <= SHOWN else strings.concatenate({shown, ", ..."})
}

@(private = "file")
is_word_character :: proc(character: byte) -> bool {
	switch character {
	case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', 0x80 ..= 0xff:
		return true
	}
	return false
}

expect_first_completions :: proc(target: Target, source: string, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	items, answered := request_completions(&session, loc)
	if !answered {
		return
	}
	labels := labels_of(items)
	if !slice.equal(labels[:min(len(expected), len(labels))], expected) {
		report(t, loc, "the best completions at <|> should be %s.\n%s\noffered: %s", summarize(expected), render_project(session.files), summarize(labels))
	}
}
