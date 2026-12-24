package testkit

import "../../src/lsp"
import "../../src/text"
import "core:slice"
import "core:strings"
import "core:testing"

@(rodata)
TOKEN_LABELS := []string{"sel", "namespace", "type", "struct", "enum", "type_parameter", "parameter", "variable", "property", "enum_member", "function", "macro", "decorator", "label"}

expect_tokens :: proc(target: Target, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc, TOKEN_LABELS), loc)
	defer end_session(session)
	if !ok {
		return
	}
	code := session.main.source
	params := lsp.Text_Document_Params{{uri_in(session.client, session.main.path)}}
	tokens, answered := request_result(session.client, "textDocument/semanticTokens/full", params, lsp.Semantic_Tokens, loc)
	if !answered {
		return
	}
	actual := code
	actual.cursor = nil
	actual.ranges = token_ranges(session.client, code.text, tokens.data)
	expected_text, actual_text := render_markers(code), render_markers(actual)
	if expected_text != actual_text {
		report(t, loc, "wrong tokens.\n--- expected\n%s\n--- actual\n%s", expected_text, actual_text)
	}
}

expect_announced_tokens :: proc(t: ^testing.T, types, modifiers: []string, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	options := default_options()
	options.token_types = types
	options.token_modifiers = modifiers
	session, ok := begin_session(t, parse_or_report(t, source, loc, TOKEN_LABELS), loc, options)
	defer end_session(session)
	if !ok {
		return
	}
	expect_tokens(session.client, source, loc)
}

expect_range_tokens :: proc(target: Target, source: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc, TOKEN_LABELS), loc)
	defer end_session(session)
	if !ok {
		return
	}
	code := session.main.source
	selected := code.ranges[0]
	for range in code.ranges {
		if range.label == "sel" {
			selected = range
		}
	}
	params := lsp.Semantic_Tokens_Range_Params {
		text_document = {uri_in(session.client, session.main.path)},
		range         = {position_in(session.client, code.text, selected.start), position_in(session.client, code.text, selected.end)},
	}
	tokens, answered := request_result(session.client, "textDocument/semanticTokens/range", params, lsp.Semantic_Tokens, loc)
	if !answered {
		return
	}
	ranges := make([dynamic]Marked_Range)
	append(&ranges, selected)
	append(&ranges, ..token_ranges(session.client, code.text, tokens.data))
	actual := code
	actual.cursor = nil
	actual.ranges = ranges[:]
	expected_text, actual_text := render_markers(code), render_markers(actual)
	if expected_text != actual_text {
		report(t, loc, "wrong tokens of the range.\n--- expected\n%s\n--- actual\n%s", expected_text, actual_text)
	}
}

expect_token_delta :: proc(target: Target, source, diff: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	t := tester_of(target)
	session, ok := begin_session(target, parse_or_report(t, source, loc), loc)
	defer end_session(session)
	if !ok {
		return
	}
	document := lsp.Text_Document_Identifier{uri_in(session.client, session.main.path)}
	first, answered := request_result(session.client, "textDocument/semanticTokens/full", lsp.Text_Document_Params{document}, lsp.Semantic_Tokens, loc)
	if !answered {
		return
	}
	type_in_editor(session.client, diff, loc)
	Answer :: struct {
		result_id: string `json:"resultId"`,
		data:      []u32,
		edits:     []lsp.Semantic_Tokens_Edit,
	}
	delta, delta_answered := request_result(session.client, "textDocument/semanticTokens/full/delta", lsp.Semantic_Tokens_Delta_Params{document, first.result_id}, Answer, loc)
	whole, whole_answered := request_result(session.client, "textDocument/semanticTokens/full", lsp.Text_Document_Params{document}, lsp.Semantic_Tokens, loc)
	if !delta_answered || !whole_answered {
		return
	}
	if len(delta.data) > 0 || delta.result_id == first.result_id {
		report(t, loc, "the answer is not a delta: %d numbers, result %q", len(delta.data), delta.result_id)
		return
	}
	applied := slice.clone_to_dynamic(first.data)
	sent := 0
	for edit in delta.edits {
		remove_range(&applied, edit.start, edit.start + edit.delete_count)
		inject_at(&applied, edit.start, ..edit.data)
		sent += len(edit.data)
	}
	if !slice.equal(applied[:], whole.data) {
		report(t, loc, "the delta leads to other tokens than the full answer:\n%v\n%v", applied[:], whole.data)
	}
	if sent >= len(whole.data) / 2 {
		report(t, loc, "the delta sends %d of %d numbers", sent, len(whole.data))
	}
}

token_ranges :: proc(client: ^Client, code: string, data: []u32, allocator := context.allocator) -> []Marked_Range {
	legend: lsp.Semantic_Tokens_Options
	if provider, is_offered := client.capabilities.semantic_tokens_provider.?; is_offered {
		legend = provider
	}
	lines := text.line_starts(code, allocator)
	ranges := make([]Marked_Range, len(data) / 5, allocator)
	line, column: u32
	for &range, i in ranges {
		token := data[i * 5:][:5]
		line += token[0]
		column = token[1] if token[0] > 0 else column + token[1]
		type := legend.legend.token_types[token[3]]
		modifiers := make([dynamic]string, allocator)
		for name, bit in legend.legend.token_modifiers {
			if token[4] & (1 << u32(bit)) != 0 {
				append(&modifiers, name)
			}
		}
		label := type
		switch type {
		case "typeParameter":
			label = "type_parameter"
		case "enumMember":
			label = "enum_member"
		}
		range = {
			label   = label,
			message = strings.join(modifiers[:], " ", allocator),
			start   = text.offset_at(code, lines, {line, column}, client.encoding),
			end     = text.offset_at(code, lines, {line, column + token[2]}, client.encoding),
		}
	}
	return ranges
}
