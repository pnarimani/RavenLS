package integration_tests

import "core:strings"
import "core:testing"

@(test)
highlights_work_in_unfinished_code :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for line in ([]string{"<read|sc<|>ore|>.", "if <read|sc<|>ore|>", "heal(<read|sc<|>ore|>,", "<write|sc<|>ore|> = ", "x := <read|sc<|>ore|> +"}) {
		for ending in ([]string{"", "\n}\n", "\n\theal(1)\n}\n\nstop :: proc() {}\n"}) {
			expect_highlights(t, strings.concatenate({"package game\n\nmain :: proc() {\n\t<write|score|> := 1\n\t", line, ending}))
		}
	}
}
