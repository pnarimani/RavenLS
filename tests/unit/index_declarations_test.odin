package unit_tests

import "../../src/index"
import "../../src/text"
import "../testkit"
import "core:slice"
import "core:testing"

@(private = "file")
expect_marked_names :: proc(t: ^testing.T, source: string, encoding := text.Encoding.Utf8, loc := #caller_location) {
	context.allocator = context.temp_allocator
	indexed := start_index(t, source, loc = loc)
	defer stop_index(indexed)
	for file in indexed.files {
		path, place := place_in_index(file.path)
		found := make([dynamic]testkit.Marked_Range)
		lines := text.line_starts(file.source.text)
		for declaration in index.declarations_in_package(indexed.snapshot, place.directory) {
			if declaration.path != path {
				continue
			}
			range := index.name_range(declaration, encoding)
			start := text.offset_at(file.source.text, lines, range.start, encoding)
			end := text.offset_at(file.source.text, lines, range.end, encoding)
			testing.expect_value(t, start, declaration.name_start, loc = loc)
			append(&found, testkit.Marked_Range{"def", "", start, end})
		}
		actual := testkit.render_markers({text = file.source.text, ranges = found[:]})
		expected := testkit.render_markers(file.source)
		testing.expectf(t, actual == expected, "%s, expected:\n%s\nbut got:\n%s", file.path, expected, actual, loc = loc)
	}
}

@(test)
the_index_holds_every_top_level_name_and_its_place :: proc(t: ^testing.T) {
	expect_marked_names(t, `
package game

import "core:fmt"
foreign import <def|library|> "system:c"

<def|MAX_HEALTH|> :: 100
<def|speed|>, <def|jump|>: int = 1, 2
_ :: 5

<def|Player|> :: struct { health: int }

@(private)
<def|heal|> :: proc(player: ^Player) {
	inner := 1
	Local :: struct {}
}

foreign library {
	@(link_name = "abs")
	<def|absolute|> :: proc "c" (value: i32) -> i32 ---
	<def|errno|>: i32
}

when ODIN_OS == .Linux {
	<def|linux_only|> :: 1
	when size_of(int) == 8 {
		foreign library {
			<def|deep|> :: proc() ---
		}
	}
} else {
	other_only :: 1
}
`)
}

@(test)
names_behind_wide_characters_keep_their_place_in_both_encodings :: proc(t: ^testing.T) {
	for encoding in text.Encoding {
		expect_marked_names(t, `
package game

<def|größe|>, <def|breite|> :: "🎮", 2
`, encoding)
	}
}

@(test)
a_broken_procedure_hides_no_other_name_from_the_index :: proc(t: ^testing.T) {
	expect_marked_names(t, `
package game

<def|before|> :: proc() {}

<def|broken|> :: proc(a: int) {
	x := .
}

<def|after|> :: proc() {}
`)
}

@(test)
the_three_dots_that_document_builtins_hide_no_other_name :: proc(t: ^testing.T) {
	expect_marked_names(t, `
package game

<def|gather|> :: proc(values: ...) -> int ---

<def|smallest|> :: proc(values: ..int) -> int ---
`)
}

@(test)
three_dots_before_a_type_hide_no_other_name :: proc(t: ^testing.T) {
	expect_marked_names(t, `
package game

<def|gather|> :: proc(values: ...int) {
	first := 1
}

<def|smallest|> :: proc() {}
`)
}

@(test)
declarations_reach_from_their_name_to_the_end_of_their_value :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := "package game\n\nfirst, second :: 1, proc() {\n\treturn\n}\n"
	indexed := start_index(t, source)
	defer stop_index(indexed)
	pieces := make([dynamic]string)
	for found in index.declarations_in_package(indexed.snapshot, at(WORKSPACE)) {
		append(&pieces, source[found.start:found.end])
	}
	slice.sort(pieces[:])
	expect_lines(t, pieces[:], {"first, second :: 1", "first, second :: 1, proc() {\n\treturn\n}"})
}
