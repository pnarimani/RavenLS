package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
ADD :: "Add 'context = runtime.default_context()'"

@(private = "file")
HEADER :: `package game

import "base:runtime"

`

@(test)
quick_fix_adds_the_context_and_the_import :: proc(t: ^testing.T) {
	expect_quick_fix(t, ADD, `
 package game

+import "base:runtime"
+
 greet :: proc() {}

 callback :: proc "c" () {
+	context = runtime.default_context()
 	gr<|>eet()
 }
`)
}

@(test)
quick_fix_covers_every_convention_without_a_context :: proc(t: ^testing.T) {
	for convention in ([]string{"c", "cdecl", "std", "stdcall", "system", "fastcall", "contextless", "none"}) {
		expect_quick_fix(t, ADD, strings.concatenate({`
 package game

 import "base:runtime"

 greet :: proc() {}

 callback :: proc "`, convention, `" () {
+	context = runtime.default_context()
 	gr<|>eet()
 }
`}, context.temp_allocator))
	}
}

@(test)
quick_fix_is_offered_for_every_way_to_call_an_odin_procedure :: proc(t: ^testing.T) {
	for call in ([]string{
		"gr<|>eet()",
		"greet(<|>)",
		"x := tw<|>ice(1)",
		"gr<|>oup(1)",
		"poly<|>morphic(1)",
		"value := greet; val<|>ue()",
		"table.on<|>_event()",
		"table->me<|>thod()",
		"defer gr<|>eet()",
		"if true { gr<|>eet() }",
		"free(al<|>locate())",
		"gr<|>eet(1, 2, 3)",
	}) {
		expect_quick_fix(t, ADD, strings.concatenate({`
 package game

 import "base:runtime"

 Table :: struct { on_event: proc(), method: proc(table: ^Table) }
 table: ^Table
 greet :: proc() {}
 twice :: proc(x: int) -> int { return x * 2 }
 group :: proc{twice}
 polymorphic :: proc(x: $T) {}
 allocate :: proc "c" () -> rawptr { return nil }
 free :: proc(p: rawptr) {}

 callback :: proc "c" () {
+	context = runtime.default_context()
 	`, call, `
 }
`}, context.temp_allocator))
	}
}

@(test)
quick_fix_is_offered_where_the_context_is_read_or_changed :: proc(t: ^testing.T) {
	for use in ([]string{"x := con<|>text", "x := context.alloc<|>ator", "x := context.allocator.da<|>ta", "context.alloc<|>ator = {}", "con<|>text.user_index = 1", "take(con<|>text.user_ptr)"}) {
		expect_quick_fix(t, ADD, strings.concatenate({`
 package game

 import "base:runtime"

 take :: proc "c" (p: rawptr) {}

 callback :: proc "c" () {
+	context = runtime.default_context()
 	`, use, `
 }
`}, context.temp_allocator))
	}
}

@(test)
quick_fix_is_not_offered_where_nothing_needs_a_context :: proc(t: ^testing.T) {
	PROGRAM :: HEADER + `Table :: struct { on_event: proc "c" () }
table: Table
greet :: proc() {}
quiet :: proc "c" () {}
Handler :: proc()
`
	for body in ([]string{
		"main :: proc() {\n\tgr<|>eet()\n}\n",
		"main :: proc \"odin\" () {\n\tgr<|>eet()\n}\n",
		"callback :: proc \"c\" () {\n\tqui<|>et()\n}\n",
		"callback :: proc \"c\" () {\n\ttable.on<|>_event()\n}\n",
		"callback :: proc \"c\" () {\n\tx := in<|>t(1)\n}\n",
		"callback :: proc \"c\" (p: rawptr) {\n\th := (Hand<|>ler)(p)\n}\n",
		"callback :: proc \"c\" () {\n\tx := le<|>n(\"word\")\n}\n",
		"callback :: proc \"c\" () {\n\tcontext = runtime.default_context()\n\tgr<|>eet()\n}\n",
		"callback :: proc \"c\" () {\n\tcontext = {}\n\tif true {\n\t\tgr<|>eet()\n\t}\n}\n",
		"callback :: proc \"c\" () {\n\tcon<|>text = runtime.default_context()\n}\n",
		"callback :: proc \"c\" () {\n\tx := <|>1\n\tgreet()\n}\n",
		"callback :: proc \"c\" () {\n\tunkn<|>own()\n}\n",
		"callback :: proc \"c\" () {\n\tmissing.gr<|>eet()\n}\n",
		"VALUE := gr<|>eet()\n",
		"callback :: proc \"c\" (x: int = gr<|>eet()) {}\n",
	}) {
		expect_no_code_action(t, ADD, strings.concatenate({PROGRAM, body}, context.temp_allocator))
	}
}

@(test)
quick_fix_looks_at_the_innermost_procedure :: proc(t: ^testing.T) {
	expect_quick_fix(t, ADD, `
 package game

 import "base:runtime"

 greet :: proc() {}

 main :: proc() {
 	callback := proc "c" () {
+		context = runtime.default_context()
 		gr<|>eet()
 	}
 }
`)
	expect_no_code_action(t, ADD, `
package game

greet :: proc() {}

callback :: proc "c" () {
	inner := proc() {
		gr<|>eet()
	}
}
`)
}

@(test)
quick_fix_goes_first_in_the_body_and_keeps_its_layout :: proc(t: ^testing.T) {
	expect_quick_fix(t, ADD, `
 package game

 import "base:runtime"

 greet :: proc() {}

 callback :: proc "c" (ready: bool) { // from the library
+    context = runtime.default_context()
     // nothing to do before this
     if !ready {
         return
     }
     gr<|>eet()
 }
`)
	expect_quick_fix(t, ADD, `
 package game

 import "base:runtime"

 greet :: proc() {}

-callback :: proc "c" () { gr<|>eet() }
+callback :: proc "c" () { context = runtime.default_context(); greet() }
`)
	expect_quick_fix(t, ADD, `
 package game

 import "base:runtime"

 greet :: proc() {}

-callback :: proc "c" () do gr<|>eet()
+callback :: proc "c" () { context = runtime.default_context(); greet() }
`)
	expect_quick_fix(t, ADD, `
 package game

 import "base:runtime"

 greet :: proc() {}

-callback :: proc "c" () {gr<|>eet()
+callback :: proc "c" () {
+	context = runtime.default_context()
+	greet()
 }
`)
}

@(test)
quick_fix_keeps_windows_line_endings :: proc(t: ^testing.T) {
	code := "package game\r\n\r\nimport \"base:runtime\"\r\n\r\ngreet :: proc() {}\r\n\r\ncallback :: proc \"c\" () {\r\n\tgr<|>eet()\r\n}\r\n"
	result := testkit.code_after_code_action(t, lsp.QUICK_FIX, ADD, code)
	testing.expect_value(t, result, "package game\r\n\r\nimport \"base:runtime\"\r\n\r\ngreet :: proc() {}\r\n\r\ncallback :: proc \"c\" () {\r\n\tcontext = runtime.default_context()\r\n\tgreet()\r\n}\r\n")
}

@(test)
quick_fix_uses_the_name_of_the_existing_import :: proc(t: ^testing.T) {
	expect_quick_fix(t, "Add 'context = rt.default_context()'", `
 package game

 import rt "base:runtime"

 greet :: proc() {}

 callback :: proc "c" () {
+	context = rt.default_context()
 	gr<|>eet()
 }
`)
}

@(test)
quick_fix_renames_the_import_when_the_name_is_taken_at_the_top :: proc(t: ^testing.T) {
	expect_quick_fix(t, "Add 'context = base_runtime.default_context()'", `
 package game

+import base_runtime "base:runtime"
+
 runtime :: 1
 greet :: proc() {}

 callback :: proc "c" () {
+	context = base_runtime.default_context()
 	gr<|>eet()
 }
`)
}

@(test)
quick_fix_does_not_count_an_import_that_names_nothing :: proc(t: ^testing.T) {
	expect_quick_fix(t, ADD, `
 package game

+import "base:runtime"
 import _ "base:runtime"

 greet :: proc() {}

 callback :: proc "c" () {
+	context = runtime.default_context()
 	gr<|>eet()
 }
`)
}

@(test)
quick_fix_is_refused_where_the_name_of_the_package_means_something_else :: proc(t: ^testing.T) {
	for shadowing in ([]string{
		"callback :: proc \"c\" (runtime: int) {\n\tgr<|>eet()\n}\n",
		"main :: proc() {\n\truntime :: 1\n\tcallback :: proc \"c\" () {\n\t\tgr<|>eet()\n\t}\n}\n",
		"callback :: proc \"c\" () -> (runtime: int) {\n\tgr<|>eet()\n\treturn\n}\n",
	}) {
		testkit.expect_refused_refactoring(t, ADD, "'runtime' means something else here", strings.concatenate({HEADER, "greet :: proc() {}\n\n", shadowing}, context.temp_allocator), kind = lsp.QUICK_FIX)
	}
}

@(test)
quick_fix_is_offered_in_unfinished_code :: proc(t: ^testing.T) {
	for ending in ([]string{"", "\n", "\n}\n", ")\n}\n", "\n\n\tx := \n}\n"}) {
		source := strings.concatenate({"package game\n\nimport \"base:runtime\"\n\ngreet :: proc(x: int) {}\n\ncallback :: proc \"c\" () {\n\tgr<|>eet(", ending}, context.temp_allocator)
		result := testkit.code_after_code_action(t, lsp.QUICK_FIX, ADD, source)
		testing.expectf(t, strings.contains(result, "() {\n\tcontext = runtime.default_context()\n\tgreet("), "not added for the ending %q:\n%s", ending, result)
	}
}

@(test)
quick_fix_ignores_a_name_declared_after_the_inserted_line :: proc(t: ^testing.T) {
	expect_quick_fix(t, ADD, `
 package game
 
 import "base:runtime"
 
 greet :: proc() {}
 
 callback :: proc "c" () {
+	context = runtime.default_context()
 	runtime := 1
 	gr<|>eet()
 }
`)
}

@(test)
quick_fix_needs_no_import_inside_the_runtime_package :: proc(t: ^testing.T) {
	expect_quick_fix(t, "Add 'context = default_context()'", `
=== ravenls.json5
 {"odin_root": "."}
=== core/empty.odin
 package empty
=== base/runtime/hooks.odin
 package runtime
 
 greet :: proc() {}
 
 callback :: proc "c" () {
+	context = default_context()
 	gr<|>eet()
 }
`)
}

@(test)
quick_fix_is_offered_for_an_error_of_the_compiler :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code :: "package game\n\nimport \"base:runtime\"\n\ncallback :: proc \"c\" () {\n\tx := [dynamic]int{1, 2}\n}\n"
	client := testkit.start_indexed_server(t, "=== start.odin\npackage start\n")
	defer testkit.disconnect(client)
	testkit.open_document(client, "game/a.odin", code)
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, "game/a.odin")},
		range         = {{5, 6}, {5, 6}},
	}
	params.ctx.only = {lsp.QUICK_FIX}
	without, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	testing.expect_value(t, len(without), 0)
	solved := lsp.Diagnostic{range = {{5, 6}, {5, 22}}, message = "Compound literals of dynamic types require a 'context' to defined"}
	params.ctx.diagnostics = {solved}
	unrelated, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	testing.expect_value(t, len(unrelated), 0)
	solved.message = "'context' has not been defined within this scope"
	params.ctx.diagnostics = {solved}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	if testing.expect_value(t, len(actions), 1) {
		testing.expect_value(t, actions[0].title, ADD)
		testing.expect_value(t, len(actions[0].diagnostics), 1)
	}
}
