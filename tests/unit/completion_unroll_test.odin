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
