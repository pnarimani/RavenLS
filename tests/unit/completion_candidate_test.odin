package unit_tests

import "../../src/features/completion"
import "../../src/lsp"
import "../../src/request"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
SOURCE :: `
=== main.odin
package main

main :: proc() {
	name := "a"
	name.to_up<|>
}
`

@(private = "file")
call_with_receiver :: proc(ctx: ^request.Context, params: lsp.Completion_Params) -> lsp.Completion_List {
	c := completion.begin(ctx, params)
	receiver := strings.last_index(ctx.file.text[:c.start], "name")
	for name in ([]string{"to_upper", "to_lower"}) {
		completion.offer(&c, {
			label  = name,
			insert = strings.concatenate({"strings.", name, "(name)"}, context.temp_allocator),
			kind   = .Method,
			start  = receiver,
			needed = {path = "core:strings"},
			edits  = {{end_of_file(ctx), "// changed\n"}},
		})
	}
	c.is_incomplete = true
	return completion.finish(&c)
}

@(private = "file")
end_of_file :: proc(ctx: ^request.Context) -> lsp.Range {
	end := len(ctx.file.text)
	return request.range_of(ctx, ctx.file, end, end)
}

@(private = "file")
start_probe :: proc(t: ^testing.T) -> ^testkit.Client {
	return testkit.start_indexed_server(t, SOURCE, features = {{completion = {complete = call_with_receiver}}})
}

@(test)
a_candidate_can_replace_what_stands_before_the_word :: proc(t: ^testing.T) {
	client := start_probe(t)
	defer testkit.stop_server(client)
	expect_completion_edit(client, "to_upper", `
=== main.odin
 package main
 
+import "core:strings"
+
 main :: proc() {
 	name := "a"
-	name.to_up<|>
+	strings.to_upper(name)
 }
+// changed
`)
}

@(test)
members_can_ask_for_another_question :: proc(t: ^testing.T) {
	client := start_probe(t)
	defer testkit.stop_server(client)
	expect_completions(client, SOURCE, {"to_upper"}, {"to_lower"})
	expect_completion_list(client, SOURCE, is_complete = false)
}
