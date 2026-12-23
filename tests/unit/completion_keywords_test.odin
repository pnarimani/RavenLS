package unit_tests

import "../testkit"
import "core:testing"

@(private = "file")
inside :: proc(code: string) -> string {
	return testkit.join_source("package game\n\nState :: struct { count: int }\nvalues: []int\n\nmain :: proc(state: State) {\n\t", code, "\n}\n")
}

@(test)
keywords_are_offered_where_they_can_stand :: proc(t: ^testing.T) {
	expect_completions(t, inside("<|>"), {"if", "for", "when", "switch", "return", "defer", "context", "using"}, {"case", "break", "continue", "fallthrough", "import", "struct", "or_else", "in"})
	expect_completions(t, inside("for {\n\t\t<|>\n\t}"), {"break", "continue"}, {"fallthrough", "case"})
	expect_completions(t, inside("for {\n\t\tif true {\n\t\t\tbr<|>\n\t\t}\n\t}"), {"break"})
	expect_completions(t, inside("switch state.count {\n\t<|>\n\t}"), {"case"})
	expect_completions(t, inside("switch state.count {\n\tcase 1:\n\t\t<|>\n\t}"), {"case", "break", "fallthrough"}, {"continue"})
	expect_completions(t, inside("for {\n\t\tcallback := proc() { <|> }\n\t}"), {"return"}, {"break", "continue"})
	expect_completions(t, inside("x := <|>"), {"proc", "cast", "transmute", "auto_cast", "context", "nil", "true"}, {"return", "for", "or_else"})
	expect_completions(t, inside("x: <|>"), {"struct", "enum", "map", "bit_set", "proc", "matrix", "distinct", "typeid"}, {"return", "cast", "nil"})
	expect_completions(t, inside("Local :: <|>"), {"struct", "enum", "union", "proc", "distinct", "bit_field"}, {"return"})
	expect_completions(t, inside("x := [<|>]int{}"), {"dynamic"}, {"return"})
	expect_completions(t, inside("if true {\n\t} else <|>"), {"if", "when", "do"}, {"for", "state"})
	expect_completions(t, inside("defer <|>"), {"if", "state"})
	expect_completions(t, inside("if state.count > 1 do <|>"), {"return", "state"})
	expect_completions(t, "package game\n\n<|>\n", {"import", "foreign", "when", "using"}, {"if", "return", "for", "context"})
	expect_completions(t, "package game\n\nEntity :: struct {\n\t<|>\n}\n", {"using"}, {"return", "Entity"})
	expect_completions(t, "package game\n\nheal :: proc(<|>) {}\n", {"using"}, {"return"})
	expect_completions(t, "package game\n\nforeign <|>\n", {"import"}, {"foreign", "return"})
	expect_completions(t, "package game\n\nforeign import lib \"system:c\"\n\nforeign li<|>\n", {"lib"}, {"import"})
}

@(test)
only_operators_follow_a_value :: proc(t: ^testing.T) {
	expect_completions(t, inside("x := state.count <|>"), {"or_else", "or_return", "in", "not_in", "if", "when"}, {"state", "return", "for", "or_break"})
	expect_completions(t, inside("for {\n\t\tx := state.count or_<|>\n\t}"), {"or_else", "or_return", "or_break", "or_continue"}, {"in"})
	expect_completions(t, inside("for value <|>"), {"in"}, {"return"})
	expect_completions(t, inside("if state.count == 1 <|>"), {"do"}, {"return"})
	expect_completions(t, "package game\n\nheal :: proc(value: $T) <|>\n", {"where"}, {"or_else", "in"})
}

@(test)
labels_follow_break_and_continue :: proc(t: ^testing.T) {
	code := "rows: for {\n\t\tother: for {}\n\t\tchoice: switch state.count {\n\t\tcase 1:\n\t\t\tbreak <|>\n\t\t}\n\t}"
	expect_completions(t, inside(code), {"rows", "choice"}, {"other", "state", "return"})
	expect_completions(t, inside("rows: for {\n\t\tchoice: switch state.count {\n\t\tcase 1:\n\t\t\tcontinue <|>\n\t\t}\n\t}"), {"rows"}, {"choice", "state"})
	expect_completions(t, inside("rows: for value in values {\n\t\tbreak ro<|>\n\t}"), {"rows"}, {"state"})
	expect_completions(t, inside("found: {\n\t\tif true {\n\t\t\tbreak fo<|>\n\t\t}\n\t}"), {"found"})
	expect_no_completions(t, inside("for {\n\t\tx := state.count or_break <|>\n\t}"))
	expect_completions(t, inside("rows: for {\n\t\tx := state.count or_break <|>\n\t}"), {"rows"}, {"state"})
	expect_no_completions(t, inside("rows: for {\n\t\tcallback := proc() { break <|> }\n\t}"))
}

@(test)
blocks_are_inserted_if_snippets_are_known :: proc(t: ^testing.T) {
	editor := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(editor)
	expect_completion_edit(editor, "if", `
 package game
 
 main :: proc() {
-	i<|>
+	if $1 {
+	$0
+}
 }
`)
}

@(test)
a_keyword_stays_a_word_if_code_follows :: proc(t: ^testing.T) {
	editor := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(editor)
	expect_completion_edit(editor, "if", `
 package game
 
 main :: proc() {
-	i<|> true {}
+	if true {}
 }
`)
}

@(test)
definitions_are_inserted_with_their_braces :: proc(t: ^testing.T) {
	editor := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(editor)
	expect_completion_edit(editor, "struct", `
 package game
 
-Entity :: st<|>
+Entity :: struct {
+	$0
+}
`)
}

@(test)
values_can_begin_with_a_type :: proc(t: ^testing.T) {
	expect_completions(t, inside("x := <|>"), {"map", "struct", "bit_set", "matrix", "union", "enum"}, {"distinct"})
	expect_completions(t, inside("x := make(ma<|>)"), {"map"})
	expect_completions(t, inside("x := map<|>[string]int{}"), {"map"})
	expect_completions(t, inside("x := struct<|>{}"), {"struct"})
	expect_completions(t, inside("x := size_of(bit_s<|>"), {"bit_set"})
	editor := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(editor)
	expect_completion_edit(editor, "map", `
 package game
 
 main :: proc() {
-	x := make(ma<|>)
+	x := make(map[$1]$0)
 }
`)
	other := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(other)
	expect_completion_edit(other, "map", `
 package game
 
 main :: proc() {
-	x := ma<|>[string]int{}
+	x := map[string]int{}
 }
`)
}

@(test)
backing_types_follow_enum_and_bit_field :: proc(t: ^testing.T) {
	for keyword in ([]string{"enum", "bit_field"}) {
		expect_completions(t, testkit.join_source("package game\n\nT :: ", keyword, " u<|> {\n}\n"), {"u8", "u32"}, {"using"})
		expect_completions(t, testkit.join_source("package game\n\nT :: ", keyword, " <|>\n"), {"u8", "int"}, {"main", "len"})
	}
}

@(test)
an_empty_file_begins_with_its_package :: proc(t: ^testing.T) {
	expect_first_completions(t, "<|>", {"package"})
	expect_completions(t, "pac<|>", {"package"})
	expect_completions(t, "// A game\n\npa<|>\n", {"package"}, {"import"})
	expect_completions(t, "package game\n\nimp<|>\n", {"import"}, {"package"})
}
