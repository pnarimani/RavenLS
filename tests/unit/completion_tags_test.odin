package unit_tests

import "../testkit"
import "core:testing"

@(test)
field_tags_are_completed :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `<|>`\n}\n", {"json", "fmt", "cbor", "jsoncomment", "usage"}, {"health", "parse"})
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `js<|>`\n}\n", {"json"}, {"fmt", "cbor"})
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"name\" fm<|>`\n}\n", {"fmt"}, {"json", "cbor"})
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"name,<|>\"`\n}\n", {"omitempty"}, {"json", "fmt"})
}

@(test)
field_tags_replace_what_was_typed :: proc(t: ^testing.T) {
	editor := testkit.start_editor(t, {snippets = true})
	defer testkit.stop_server(editor)
	expect_completion_edit(editor, "json", `
 package game

 Entity :: struct {
-	name: string `+"`js<|>`"+`
+	name: string `+"`json:\"$1\"`"+`
 }
`)
}

@(test)
field_tags_in_double_quotes_escape_the_quotes_of_their_value :: proc(t: ^testing.T) {
	expect_tag_edit(t, "json", `
 package game

 Entity :: struct {
-	name: string "js<|>"
+	name: string "json:\\"$1\\""
 }
`)
	expect_tag_edit(t, "fmt", `
 package game

 Entity :: struct {
-	name: string "json:\"name\" fm<|>"
+	name: string "json:\"name\" fmt:\\"$1\\""
 }
`)
	expect_tag_edit(t, "json", `
 package game

 Entity :: struct {
-	name: string "js<|>
+	name: string "json:\\"$1\\"
 }
`)
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string \"json:\\\"name\\\" <|>\"\n}\n", {"fmt"}, {"json"})
}

@(private = "file")
expect_tag_edit :: proc(t: ^testing.T, accept, diff: string, loc := #caller_location) {
	editor := testkit.start_editor(t, {snippets = true}, loc)
	defer testkit.stop_server(editor, loc)
	expect_completion_edit(editor, accept, diff, loc)
}

@(test)
field_tags_in_double_quotes_are_completed_without_snippets :: proc(t: ^testing.T) {
	editor := testkit.start_editor(t, {})
	defer testkit.stop_server(editor)
	expect_completion_edit(editor, "json", `
 package game

 Entity :: struct {
-	name: string "js<|>"
+	name: string "json:\"\""
 }
`)
}

@(test)
field_tag_keys_wait_to_be_asked_for_after_a_quote :: proc(t: ^testing.T) {
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string \"<|>\"\n}\n", typed = "\"")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string \"<|>\n}\n", typed = "\"")
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string \"<|>\"\n}\n", {"json"})
}

@(test)
field_tag_keys_that_have_a_value_keep_it :: proc(t: ^testing.T) {
	expect_tag_edit(t, "json", "\n package game\n\n Entity :: struct {\n-\tname: string `js<|>:\"name\"`\n+\tname: string `json:\"name\"`\n }\n")
	expect_tag_edit(t, "json", "\n package game\n\n Entity :: struct {\n-\tname: string `js<|>:`\n+\tname: string `json:\"$1\"`\n }\n")
	expect_tag_edit(t, "json", "\n package game\n\n Entity :: struct {\n-\tname: string \"js<|>:\\\"name\\\"\"\n+\tname: string \"json:\\\"name\\\"\"\n }\n")
	expect_tag_edit(t, "json", "\n package game\n\n Entity :: struct {\n-\tname: string \"js<|>:\"\n+\tname: string \"json:\\\\\"$1\\\\\"\"\n }\n")
	expect_tag_edit(t, "fmt", "\n package game\n\n Entity :: struct {\n-\tname: string `<|>json:\"name\"`\n+\tname: string `fmt:\"$1\" json:\"name\"`\n }\n")
	expect_tag_edit(t, "fmt", "\n package game\n\n Entity :: struct {\n-\tname: string `cbor:\"a\" <|>json:\"name\"`\n+\tname: string `cbor:\"a\" fmt:\"$1\" json:\"name\"`\n }\n")
}

@(test)
field_tag_keys_written_after_the_cursor_are_not_offered_again :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `<|> json:\"name\"`\n}\n", {"fmt", "cbor"}, {"json"})
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `js<|>:\"a\" json:\"name\"`\n}\n", {"jsoncomment"}, {"json"})
}

@(test)
json_options_are_offered_only_after_the_name_of_the_key :: proc(t: ^testing.T) {
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"<|>\"`\n}\n")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"na<|>\"`\n}\n")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"om<|>\"`\n}\n")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"na<|>me,\"`\n}\n")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"name,omitempty,<|>\"`\n}\n")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"<|>,omitempty\"`\n}\n")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string \"json:\\\"<|>\\\"\"\n}\n")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `fmt:\"v,<|>\"`\n}\n")
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\",<|>\"`\n}\n", {"omitempty"})
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"name,om<|>\"`\n}\n", {"omitempty"})
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"name,omit<|>empty\"`\n}\n", {"omitempty"})
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string \"json:\\\"name,<|>\\\"\"\n}\n", {"omitempty"})
}

@(test)
field_tags_offer_nothing_past_text_that_is_no_tag :: proc(t: ^testing.T) {
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:x fm<|>`\n}\n")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string \"json:x fm<|>\"\n}\n")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `a\"fm<|>`\n}\n")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string \"a\\nfm<|>\"\n}\n")
	expect_no_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"a\"\nfm<|>`\n}\n")
}
