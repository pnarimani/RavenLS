package unit_tests

import "../testkit"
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
