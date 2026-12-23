package unit_tests

import "../../src/text"
import "../testkit"
import "core:math/rand"
import "core:slice"
import "core:testing"
import "core:unicode/utf16"

@(private = "file")
MIXED_SCRIPTS :: `package game

// größe 日本 𝄞 clef <|>end
score := 1`

@(test)
utf8_positions_count_bytes_from_the_line_start :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	marked, _ := testkit.parse_markers(MIXED_SCRIPTS)
	cursor := marked.cursor.?
	lines := text.line_starts(marked.text)

	position := text.position_at(marked.text, lines, cursor, .Utf8)
	testing.expect_value(t, int(position.character), len("// größe 日本 𝄞 clef "))
	testing.expect_value(t, text.offset_at(marked.text, lines, position, .Utf8), cursor)
}

@(test)
utf16_positions_count_code_units_from_the_line_start :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	marked, _ := testkit.parse_markers(MIXED_SCRIPTS)
	cursor := marked.cursor.?
	lines := text.line_starts(marked.text)

	units: [64]u16
	expected := utf16.encode_string(units[:], "// größe 日本 𝄞 clef ")
	position := text.position_at(marked.text, lines, cursor, .Utf16)
	testing.expect_value(t, int(position.character), expected)
	testing.expect_value(t, text.offset_at(marked.text, lines, position, .Utf16), cursor)
}

@(test)
every_kind_of_line_ending_starts_a_new_line :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	sources := []string{"one\n<|>two", "one\r\n<|>two", "one\r<|>two", "one\n\r<|>two"}
	for source in sources {
		marked, _ := testkit.parse_markers(source)
		lines := text.line_starts(marked.text)
		testing.expect_value(t, int(lines[len(lines) - 1]), marked.cursor.?)
		position := text.position_at(marked.text, lines, marked.cursor.?, .Utf16)
		testing.expect_value(t, position.character, 0)
	}
}

@(test)
positions_past_the_end_of_a_line_stop_before_its_line_ending :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for source in ([]string{"one<|>\ntwo", "one<|>\r\ntwo", "one<|>\rtwo", "one<|>"}) {
		marked, _ := testkit.parse_markers(source)
		lines := text.line_starts(marked.text)
		position := text.position_at(marked.text, lines, marked.cursor.?, .Utf16)
		position.character += 50
		for encoding in text.Encoding {
			testing.expect_value(t, text.offset_at(marked.text, lines, position, encoding), marked.cursor.?)
		}
	}
}

@(test)
positions_past_the_last_line_stop_at_the_end :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "one\ntwo"
	beyond := text.Position{line = max(u32), character = max(u32)}
	for encoding in text.Encoding {
		testing.expect_value(t, text.offset_at(code, text.line_starts(code), beyond, encoding), len(code))
	}
}

@(test)
positions_inside_a_character_move_to_its_start :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	marked, _ := testkit.parse_markers("a<|>𝄞")
	lines := text.line_starts(marked.text)
	for encoding in text.Encoding {
		position := text.position_at(marked.text, lines, marked.cursor.?, encoding)
		position.character += 1
		testing.expect_value(t, text.offset_at(marked.text, lines, position, encoding), marked.cursor.?)
	}
}

@(test)
replacing_text_in_a_buffer_updates_its_lines :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	change, problem := testkit.parse_diff(`
 package game

-score := <sel|1|>
+score := 2
+lives := 3
`)
	testing.expect_value(t, problem, "")
	before := change.before[0].source
	selection := before.ranges[0]

	buffer: text.Buffer
	text.set_content(&buffer, before.text)
	text.replace(&buffer, selection.start, selection.end, "2\nlives := 3")

	testing.expect_value(t, text.content(buffer), change.after[0].source.text)
	testing.expect(t, slice.equal(buffer.lines[:], text.line_starts(change.after[0].source.text)))
}

@(test)
lines_stay_correct_through_random_edits :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	state := rand.create(t.seed)
	context.random_generator = rand.default_random_generator(&state)
	pieces := []string{"a", "\n", "\r", "\r\n", "é", "bc\nde\r\n", "\n\n", ""}

	buffer: text.Buffer
	text.set_content(&buffer, "package game\r\n\r\nscore := 1\n")
	for _ in 0 ..< 5_000 {
		start := rand.int_max(len(buffer.content) + 1)
		end := min(len(buffer.content), start + rand.int_max(4))
		if len(buffer.content) > 200 {
			end = len(buffer.content)
		}
		text.replace(&buffer, start, end, rand.choice(pieces))

		expected := text.line_starts(text.content(buffer))
		if !testing.expectf(t, slice.equal(buffer.lines[:], expected), "%q: got lines %v, expected %v", text.content(buffer), buffer.lines, expected) {
			return
		}
	}
}

@(test)
edits_apply_together_regardless_of_their_order :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	marked, _ := testkit.parse_markers("<b|heal|>(1)\n<a|<|>|>heal(<c|2|>)\n", {"a", "b", "c"})
	lines := text.line_starts(marked.text)
	edits := make([]text.Edit, 3)
	for range, i in marked.ranges {
		edits[len(edits) - 1 - i] = text.Edit {
			range    = text.range_at(marked.text, lines, range.start, range.end, .Utf16),
			new_text = "restore" if range.label == "b" else "game." if range.label == "a" else "3",
		}
	}
	result, ok := text.apply_edits(marked.text, edits, .Utf16)
	testing.expect(t, ok)
	testing.expect_value(t, result, "restore(1)\ngame.heal(3)\n")
}

@(test)
overlapping_edits_are_refused :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	marked, _ := testkit.parse_markers("<a|one <b|two|>|>", {"a", "b"})
	lines := text.line_starts(marked.text)
	edits := make([]text.Edit, 2)
	for range, i in marked.ranges {
		edits[i].range = text.range_at(marked.text, lines, range.start, range.end, .Utf8)
	}
	_, ok := text.apply_edits(marked.text, edits, .Utf8)
	testing.expect(t, !ok)
}
