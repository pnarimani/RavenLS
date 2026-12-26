package unit_tests

import "../testkit"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
LOOPED :: `
package game

Color :: enum {Red, Green}
WIDTH :: 4
TYPED : u8 : 8
HUGE :: 2000
NOTHING :: 0
HALF : f32 : 2
NAME :: "ab"
SHADE :: Color.Red

main :: proc(items: []int, table: map[int]int) {
	arr: [4]int
	grown: [dynamic]int
	text := "ab"
	flags: bit_set[Color]
	count := 4
	CODE
}
`

@(private = "file")
looped :: proc(code: string) -> string {
	source, _ := strings.replace(LOOPED, "CODE", code, 1, context.temp_allocator)
	return source
}

@(test)
a_labelled_loop_is_offered_its_directives :: proc(t: ^testing.T) {
	expect_completions(t, looped("outer: #<|>"), {"unroll", "reverse", "partial", "simd"}, {"assert"})
	expect_first_completions(t, looped("outer: #<|>"), {"type", "soa", "simd"})
	expect_completions(t, looped("outer: #unr<|> for x in arr {}"), {"unroll"})
	expect_completions(t, looped("outer: #unroll <|>"), {"for"}, {"if", "count"})
}

@(test)
only_a_loop_follows_an_unroll :: proc(t: ^testing.T) {
	for code in ([]string{"#unroll <|>", "#unroll fo<|>", "#unroll(2) <|>", "#unroll(2) fo<|>", "#unroll(WIDTH, tail = .None) <|>"}) {
		expect_completions(t, looped(code), {"for"}, {"if", "return", "count", "arr", "in", "or_else", "when"})
	}
	expect_completions(t, "package game\n\nmain :: proc() {\n\t#unroll(2) <|>\n", {"for"}, {"if", "in"})
}

@(test)
other_calls_of_directives_are_followed_by_operators :: proc(t: ^testing.T) {
	expect_completions(t, looped("x := #config(A, 1) <|>"), {"or_else"}, {"for"})
}

@(test)
the_loop_after_an_unroll_is_inserted_whole :: proc(t: ^testing.T) {
	editor := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(editor)
	expect_completion_edit(editor, "for", `
 package game
 
 main :: proc() {
-	#unroll(2) fo<|>
+	#unroll(2) for $1 in $2 {
+	$0
+}
 }
`)
}

@(test)
an_unroll_count_is_a_constant_that_fits :: proc(t: ^testing.T) {
	refused := []string{"HUGE", "NOTHING", "HALF", "NAME", "SHADE", "Color", "count", "arr", "items", "tail", "main"}
	expect_completions(t, looped("#unroll(<|>) for x in items {}"), {"WIDTH", "TYPED"}, refused)
	expect_completions(t, looped("#unroll(WI<|>) for x in items {}"), {"WIDTH"}, refused)
	expect_completions(t, looped("#unroll(<|>"), {"WIDTH"}, refused)
}

@(test)
only_the_tail_follows_an_unroll_count :: proc(t: ^testing.T) {
	refused := []string{"count", "arr", "items", "table", "text", "WIDTH", "TYPED", "main", "Color"}
	expect_completions(t, looped("#unroll(3, <|>) for x in items {}"), {"tail"}, refused)
	expect_completions(t, looped("#unroll(WIDTH, t<|>) for x in 0 ..< count {}"), {"tail"}, refused)
	expect_completions(t, looped("#unroll(3, t<|>"), {"tail"}, refused)
	expect_no_completions(t, looped("#unroll(3, tail = .Loop, <|>) for x in items {}"))
}

@(test)
a_tail_is_one_of_its_values :: proc(t: ^testing.T) {
	HEADER :: "package game\n\nimport \"base:intrinsics\"\n\nREST :: intrinsics.Unroll_Tail.Loop\nWIDTH :: 4\n\nmain :: proc(items: []int) {\n\tcount := 4\n\t"
	for code in ([]string{"#unroll(3, tail = <|>) for x in items {}", "#unroll(3, tail = <|>"}) {
		source := strings.concatenate({HEADER, code, "\n}\n"}, context.temp_allocator)
		expect_completions(t, source, {".Loop", ".Unrolled", ".None", "REST"}, {"WIDTH", "count", "items", "main", "intrinsics", "tail"})
	}
}

@(test)
a_loop_with_three_parts_is_unrolled_once :: proc(t: ^testing.T) {
	for loop in ([]string{"for i := 0; i < count; i += 1 {}", "for ; count > 0; {}", "for count > 0 {}", "for {}"}) {
		code := strings.concatenate({"#unroll(<|>) ", loop}, context.temp_allocator)
		expect_completions(t, looped(code), {"1"}, {"WIDTH", "TYPED", "count", "tail"})
	}
	expect_completions(t, looped("#unroll(<|>) for x in Color {}"), {"WIDTH"}, {"1"})
	expect_completions(t, looped("#unroll(<|>) for x in ([2]int{}) {}"), {"WIDTH"}, {"1"})
}

@(test)
a_full_unroll_loops_over_what_has_a_known_length :: proc(t: ^testing.T) {
	excluded := []string{"items", "grown", "table", "flags", "text"}
	expect_completions(t, looped("#unroll for x in <|>"), {"arr", "Color", "NAME", "WIDTH"}, excluded)
	expect_completions(t, looped("#unroll for x, i in <|> {}"), {"arr"}, excluded)
	expect_first_completions(t, "package game\n\nColor :: enum {Red}\n\nmain :: proc(count: int) {\n\tother: int\n\tarr: [4]int\n\t#unroll for x in <|>\n}\n", {"arr", "Color"})
}

@(test)
an_unroll_in_groups_loops_over_lengths_of_run_time :: proc(t: ^testing.T) {
	excluded := []string{"table", "flags", "text", "NAME"}
	expect_completions(t, looped("#unroll(2) for x in <|>"), {"arr", "items", "grown", "Color", "count"}, excluded)
	expect_completions(t, looped("#unroll(WIDTH, tail = .Unrolled) for &x in <|> {}"), {"items"}, excluded)
	expect_first_completions(t, "package game\n\nmain :: proc(items: []int) {\n\tother: int\n\t#unroll(2) for x in <|>\n}\n", {"items"})
}

@(test)
soa_and_simd_values_follow_the_compiler :: proc(t: ^testing.T) {
	HEADER :: "package game\n\nS :: struct {a: int}\nWIDE : cstring : \"ab\"\n\nmain :: proc(cells: #soa[]S, rows: ^[]int) {\n\tfixed: #soa[4]S\n\tlanes: #simd[4]int\n\tsome: [dynamic; 8]int\n\t"
	expect_completions(t, HEADER + "#unroll for x in <|>\n}\n", {"fixed"}, {"cells", "lanes", "some", "WIDE", "rows"})
	expect_completions(t, HEADER + "#unroll(2) for x in <|>\n}\n", {"fixed", "cells", "some"}, {"lanes", "WIDE", "rows"})
}

@(test)
other_loops_still_loop_over_everything :: proc(t: ^testing.T) {
	expect_completions(t, looped("for x in <|>"), {"arr", "items", "table", "flags", "text", "NAME"})
	expect_completions(t, looped("for x in 0 ..< <|>"), {"WIDTH", "count"})
	expect_completions(t, looped("#unroll for x in arr {\n\t\tif x in <|>\n\t}"), {"table", "flags"})
}

@(test)
an_unroll_is_inserted_with_its_loop :: proc(t: ^testing.T) {
	editor := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(editor)
	expect_completion_edit(editor, "unroll", `
 package game
 
 main :: proc() {
-	#unro<|>
+	#unroll for $1 in $2 {
+	$0
+}
 }
`)
	other := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(other)
	expect_completion_edit(other, "unroll(N)", `
 package game
 
 main :: proc() {
-	#unro<|>
+	#unroll(${1:4}) for $2 in $3 {
+	$0
+}
 }
`)
}

@(test)
an_unroll_stays_a_word_if_its_loop_is_there :: proc(t: ^testing.T) {
	editor := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(editor)
	expect_completion_edit(editor, "unroll", `
 package game
 
 main :: proc() {
-	#unro<|> for x in ([2]int{}) {}
+	#unroll for x in ([2]int{}) {}
 }
`)
	expect_completions(t, looped("#unro<|>"), {"unroll"}, {"unroll(N)"})
	other := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(other)
	expect_completions(other, looped("#unro<|> for x in arr {}"), {"unroll"}, {"unroll(N)"})
}

@(private = "file")
EVERYTHING :: `
package game

Color :: enum {Red, Green}
Holder :: struct {items: []int, weights: [2]f32, size: int, name: string, ratio: f32}
Empty :: struct {name: string}
WIDTH :: 4
RATIO :: 0.5

fixed_result :: proc() -> [2]int { return {} }
slice_result :: proc() -> []int { return nil }
no_result :: proc() {}
map_result :: proc() -> map[int]int { return nil }
grouped :: proc{slice_result}
length_of :: proc() -> int { return 0 }

main :: proc(holder: Holder, pointer: ^Holder, empty: Empty, table: map[int]int) {
	arr: [4]int
	items: []int
	array_pointer := &arr
	count := 4
	ratio: f32
	flag: bool
	text := "ab"
	CODE
}
`

@(private = "file")
expect_exactly :: proc(t: ^testing.T, code: string, expected: []string, loc := #caller_location) {
	source, _ := strings.replace(EVERYTHING, "CODE", code, 1, context.temp_allocator)
	editor := testkit.start_editor(t, {})
	defer testkit.stop_server(editor)
	offered := make([dynamic]string, context.temp_allocator)
	for label in testkit.offered_labels(editor, source, loc) {
		if !strings.has_prefix(label, "ODIN_") {
			append(&offered, label)
		}
	}
	slice.sort(offered[:])
	wanted := slice.clone(expected, context.temp_allocator)
	slice.sort(wanted)
	testing.expectf(t, slice.equal(offered[:], wanted), "%q offers %v, not %v", code, offered[:], wanted, loc = loc)
}

@(test)
a_full_unroll_offers_nothing_it_cannot_loop_over :: proc(t: ^testing.T) {
	expected := []string{"arr", "holder", "pointer", "Color", "WIDTH", "fixed_result", "len", "cap", "size_of", "align_of", "offset_of", "min", "max", "abs", "clamp", "card"}
	expect_exactly(t, "#unroll for x in <|>", expected)
}

@(test)
a_grouped_unroll_offers_nothing_it_cannot_loop_over :: proc(t: ^testing.T) {
	expected := []string{"arr", "items", "holder", "pointer", "count", "Color", "WIDTH", "fixed_result", "slice_result", "grouped", "length_of", "len", "cap", "size_of", "align_of", "offset_of", "min", "max", "abs", "clamp", "card"}
	expect_exactly(t, "#unroll(2) for x in <|>", expected)
	expect_exactly(t, "#unroll(2) for x in (<|>", expected)
}

@(test)
a_bound_of_an_unrolled_range_is_an_integer :: proc(t: ^testing.T) {
	builtins := []string{"len", "cap", "size_of", "align_of", "offset_of", "min", "max", "abs", "clamp", "card"}
	grouped := slice.concatenate([][]string{builtins, {"count", "WIDTH", "holder", "pointer", "length_of"}}, context.temp_allocator)
	expect_exactly(t, "#unroll(2) for x in 0 ..< <|>", grouped)
	expect_exactly(t, "#unroll(2) for x in count + <|>", grouped)
	expect_exactly(t, "#unroll for x in 0 ..= <|>", slice.concatenate([][]string{builtins, {"WIDTH"}}, context.temp_allocator))
}

@(test)
a_member_in_an_unrolled_loop_is_one_it_can_loop_over :: proc(t: ^testing.T) {
	expect_exactly(t, "#unroll(2) for x in holder.<|>", {"items", "weights", "size"})
	expect_exactly(t, "#unroll for x in pointer.<|>", {"weights"})
	expect_exactly(t, "#unroll(2) for x in 0 ..< holder.<|>", {"size"})
}

@(test)
the_header_of_an_unrolled_loop_offers_only_what_can_stand_there :: proc(t: ^testing.T) {
	for code in ([]string{"#unroll for <|>", "#unroll(2) for &<|>", "#unroll for x, <|> in arr {}", "#unroll(2) for x<|>"}) {
		expect_exactly(t, code, {})
	}
	expect_exactly(t, "#unroll for x <|>", {"in"})
	expect_exactly(t, "#unroll(2) for x, i <|>", {"in"})
	expect_exactly(t, "#unroll for x in arr <|>", {"do"})
	expect_exactly(t, "#unroll(WIDTH * <|>) for x in items {}", {"WIDTH"})
	expect_exactly(t, "#unroll(WIDTH <|>) for x in items {}", {})
	expect_exactly(t, "#unroll(2, tail = .Loop <|>) for x in items {}", {})
	expect_exactly(t, "#unroll(3, tail = s<|>) for x in items {}", {})
}

@(test)
the_body_of_an_unrolled_loop_offers_everything :: proc(t: ^testing.T) {
	expect_completions(t, looped("#unroll for x in arr {\n\t\t<|>\n\t}"), {"table", "text", "count", "if"})
	expect_completions(t, looped("#unroll(2) for x in 0 ..< len(<|>) {}"), {"table", "text", "items"})
}
