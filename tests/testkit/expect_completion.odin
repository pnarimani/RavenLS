package testkit

import "../../src/lsp"
import "../../src/text"
import "base:runtime"
import "core:slice"
import "core:strings"
import "core:testing"

expect_completions :: proc(target: Target, source: string, includes: []string = nil, excludes: []string = nil, typed := "", loc := #caller_location) {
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
	items, answered := request_completions(&session, loc, typed)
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

complete_once :: proc(client: ^Client, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	session, ok := begin_session(client, parse_or_report(client.t, source, loc), loc)
	defer end_session(session)
	if ok {
		request_completions(&session, loc)
	}
}

expect_no_completions :: proc(target: Target, source: string, typed := "", loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	items, answered := request_completions(&session, loc, typed)
	if answered && len(items) > 0 {
		report(t, loc, "nothing should be offered at <|>.\n%s\noffered: %s", render_project(session.files), summarize(labels_of(items)))
	}
}

expect_completion_list :: proc(target: Target, source: string, is_complete: bool, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	main := session.main.source
	params := lsp.Completion_Params {
		text_document = {uri_in(session.client, session.main.path)},
		position      = position_in(session.client, main.text, main.cursor.? or_else 0),
	}
	params.ctx.trigger_kind = .Invoked
	list, answered := request_result(session.client, "textDocument/completion", params, lsp.Completion_List, loc)
	if answered && list.is_incomplete == is_complete {
		report(t, loc, "a list of %d completions calls itself %s.\n%s", len(list.items), "incomplete" if is_complete else "complete", render_project(session.files))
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
	item, is_offered := resolved_item(&session, items, accept, loc)
	if !is_offered {
		return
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

Expected_Completion :: struct {
	kind:              lsp.Completion_Item_Kind,
	detail:            string,
	label_detail:      string,
	documentation:     string,
	commit_characters: string,
	is_deprecated:     bool,
}

expect_completion_item :: proc(target: Target, source, label: string, expected: Expected_Completion, edited := "", loc := #caller_location) {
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
	if edited != "" {
		change_document(session.client, session.main.path, edited)
	}
	item, is_offered := resolved_item(&session, items, label, loc)
	if !is_offered {
		return
	}
	details := item.label_details.? or_else {}
	documentation := item.documentation.? or_else {}
	actual := Expected_Completion {
		kind              = item.kind.? or_else .Text,
		detail            = item.detail,
		label_detail      = details.detail,
		documentation     = documentation.value,
		commit_characters = strings.concatenate(item.commit_characters),
		is_deprecated     = item.is_deprecated.? or_else len(item.tags) > 0,
	}
	if actual != expected {
		report(t, loc, "%q is described wrongly at <|>.\n%s\nexpected: %v\nactual: %v", label, render_project(session.files), expected, actual)
	}
}

is_completion_offered :: proc(client: ^Client, source, label: string, loc := #caller_location) -> bool {
	return slice.contains(offered_labels(client, source, loc), label)
}

offered_labels :: proc(client: ^Client, source: string, loc := #caller_location) -> []string {
	context.allocator = context.temp_allocator
	session, has_begun := begin_session(client, parse_or_report(client.t, source, loc), loc)
	if !has_begun {
		return nil
	}
	defer end_session(session)
	items, _ := request_completions(&session, loc)
	return labels_of(items)
}

start_editor :: proc(t: ^testing.T, support: lsp.Completion_Item_Support, loc := #caller_location) -> ^Client {
	options := default_options()
	options.completion_items = support
	return start_in_process_server(t, nil, options, loc)
}

@(private = "file")
resolved_item :: proc(session: ^Session, items: []lsp.Completion_Item, label: string, loc: runtime.Source_Code_Location) -> (item: lsp.Completion_Item, ok: bool) {
	index, is_offered := slice.linear_search(labels_of(items), label)
	if !is_offered {
		report(session.client.t, loc, "%q is not offered at <|>.\n%s\noffered: %s", label, render_project(session.files), summarize(labels_of(items)))
		return
	}
	item = items[index]
	if provider, _ := session.client.capabilities.completion_provider.?; provider.resolve_provider {
		item = request_result(session.client, "completionItem/resolve", item, lsp.Completion_Item, loc) or_else item
	}
	return item, true
}

@(private = "file")
request_completions :: proc(session: ^Session, loc: runtime.Source_Code_Location, typed := "") -> (items: []lsp.Completion_Item, ok: bool) {
	cursor, has_cursor := session.main.source.cursor.?
	if !has_cursor {
		report(session.client.t, loc, "the test's code has no cursor <|>")
		return
	}
	params := lsp.Completion_Params {
		text_document = {uri_in(session.client, session.main.path)},
		position      = position_in(session.client, session.main.source.text, cursor),
	}
	params.ctx.trigger_kind = .Trigger_Character if typed != "" else .Invoked
	params.ctx.trigger_character = typed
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

expect_completions_while_typing :: proc(target: Target, source: string, unknown: []string = nil, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	code := session.main.source.text
	start, finish, is_marked := selection_in(session.main.source)
	if !is_marked {
		report(t, loc, "mark the code to type with <sel|...|>")
		return
	}
	is_quoted := false
	for end in start ..= finish {
		if end > start && code[end - 1] == '"' {
			is_quoted = !is_quoted
		}
		current := strings.concatenate({code[:end], code[finish:]})
		change_document(session.client, session.main.path, current)
		params := lsp.Completion_Params {
			text_document = {uri_in(session.client, session.main.path)},
			position      = position_in(session.client, current, end),
		}
		params.ctx.trigger_kind = .Invoked
		list, answered := request_result(session.client, "textDocument/completion", params, lsp.Completion_List, loc)
		if !answered {
			return
		}
		if end == start || is_quoted || !is_word_character(code[end - 1]) || code[end - 1] >= '0' && code[end - 1] <= '9' {
			continue
		}
		first, last := end, end
		for first > start && is_word_character(code[first - 1]) {
			first -= 1
		}
		for last < finish && is_word_character(code[last]) {
			last += 1
		}
		word := code[first:last]
		if slice.contains(unknown, word) {
			continue
		}
		labels := labels_of(list.items)
		is_offered := false
		for label in labels {
			is_offered ||= label == word || strings.trim_prefix(label, ".") == word || strings.trim_suffix(label, " =") == word || strings.trim(label, "()") == word
		}
		if !is_offered {
			report(t, loc, "%q is not offered after typing\n%s<|>\noffered: %s", word, code[start:end], summarize(labels))
			return
		}
	}
}
