package unit_tests

import "../testkit"
import "core:testing"

@(test)
markers_are_removed_from_the_code :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	marked, problem := testkit.parse_markers("<def|speed|> := <ref|sp<|>eed|> * <sel|2 + 3|>")
	testing.expect_value(t, problem, "")
	testing.expect_value(t, marked.text, "speed := speed * 2 + 3")
}

@(test)
markers_remember_the_cursor_and_the_named_ranges :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	marked, _ := testkit.parse_markers("<def|speed|> := <ref|sp<|>eed|> * <error: not a number|two|>")

	testing.expect_value(t, marked.text[marked.cursor.?:], "eed * two")
	testing.expect_value(t, len(marked.ranges), 3)

	labels := [3]string{"def", "ref", "error"}
	texts := [3]string{"speed", "speed", "two"}
	for range, i in marked.ranges {
		testing.expect_value(t, range.label, labels[i])
		testing.expect_value(t, marked.text[range.start:range.end], texts[i])
	}
	testing.expect_value(t, marked.ranges[2].message, "not a number")
}

@(test)
ordinary_operators_are_not_markers :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := "ok := a < b | c && x << 2 > 1 || p <= q"
	marked, problem := testkit.parse_markers(source)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, marked.text, source)
	testing.expect_value(t, len(marked.ranges), 0)
}

@(test)
malformed_markers_are_reported :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	cases := []struct {source, problem: string}{
		{"<def|speed", "marker <def| is never closed with |>"},
		{"speed|>", "|> closes no marker"},
		{"<deff|speed|>", "<deff| is not a known marker"},
		{"a<|>b<|>c", "there is more than one cursor <|>"},
	}
	for c in cases {
		_, problem := testkit.parse_markers(c.source)
		testing.expect_value(t, problem, c.problem)
	}
}

@(test)
rendering_restores_the_marked_code :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	sources := []string{
		"<def|speed|> := <ref|sp<|>eed|>",
		"player.<|>",
		"<sel|a + <ref|b|>|> * <error: not a number|two|>",
		"<ref|speed<|>|>\nnext",
		"empty <def||> range",
	}
	for source in sources {
		marked, problem := testkit.parse_markers(source)
		testing.expect_value(t, problem, "")
		testing.expect_value(t, testkit.render_markers(marked), source)
	}
}
