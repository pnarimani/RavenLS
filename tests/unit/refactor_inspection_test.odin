package unit_tests

import "../../src/lsp"
import "../../src/refactor"
import "../../src/request"
import "../../src/sema"
import "../../src/syntax"
import "../../src/usages"
import "../testkit"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
double_the_return :: proc(ctx: ^request.Context, params: lsp.Text_Document_Params) -> []string {
	search: usages.Search
	usages.begin(&search, ctx)
	defer usages.end(&search)
	plan: refactor.Plan
	refactor.begin(&plan, &search)
	at := strings.index(ctx.file.text, "return ") + len("return ")
	refactor.replace(&plan, ctx.file, at, at + 1, "count")
	seen := make([dynamic]string)
	Seen :: struct {
		names: ^[dynamic]string,
		at:    int,
	}
	data := Seen{&seen, at}
	plan.inspection = {&data, proc(data: rawptr, plan: ^refactor.Plan, file: refactor.Checked_File) {
		seen := (^Seen)(data)
		offset := refactor.new_offset(plan, file.path, seen.at)
		occurrence, _ := sema.occurrence_at(file.new_session, file.new_file, offset)
		kind := fmt.aprint(occurrence.symbol.kind) if occurrence.symbol != nil else "nothing"
		append(seen.names, strings.concatenate({syntax.ident_at(file.new_file, offset).name, " is a ", kind}))
		refactor.refuse(plan, "seen enough")
	}}
	refactor.check(&plan)
	append(&seen, plan.reason)
	return slice.clone(seen[:])
}

@(test)
an_inspection_sees_every_changed_file_as_it_will_be :: proc(t: ^testing.T) {
	options := testkit.default_options()
	options.features = {{methods = {request.method("test/doubleTheReturn", double_the_return)}}}
	options.services = nil
	client := connect(t, "\n=== main.odin\npackage game\n\ncount := 2\n\nf :: proc() -> int {\n\treturn 1\n}\n", options)
	defer testkit.disconnect(client)
	answer, _ := testkit.request_result(client, "test/doubleTheReturn", document_params(client, "main.odin"), []string)
	testing.expect(t, slice.equal(answer, []string{"count is a Variable", "seen enough"}), fmt.tprintf("%q", answer))
}
