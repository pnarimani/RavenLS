package unit_tests

import "../testkit"
import "core:testing"

@(test)
field_tags_are_completed :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `<|>`\n}\n", {"json", "fmt", "cbor", "jsoncomment", "usage"}, {"health", "parse"})
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `js<|>`\n}\n", {"json"}, {"fmt", "cbor"})
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"name\" fm<|>`\n}\n", {"fmt"}, {"json", "cbor"})
	expect_completions(t, "package game\n\nEntity :: struct {\n\tname: string `json:\"<|>\"`\n}\n", {"omitempty"}, {"json", "fmt"})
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
