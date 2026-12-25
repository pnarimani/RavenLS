package e2e_tests

import "core:testing"

@(private = "file")
TITLE :: "Add 'context = runtime.default_context()'"

@(private = "file")
PROBLEM :: "'context' has not been defined within this scope"

@(test)
quick_fix_solves_the_error_of_the_compiler_about_a_call_without_a_context :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

greet :: proc() {}

callback :: proc "c" () {
	greet()
}
`)
	defer stop_server(client)
	expect_diagnostics(client, `
package game

greet :: proc() {}

callback :: proc "c" () {
	<error: 'context' has not been defined within this scope, but is required for this procedure call|greet()|>
}
`)
	expect_quick_fix(client, TITLE, `
 package game
 
+import "base:runtime"
+
 greet :: proc() {}
 
 callback :: proc "c" () {
+	context = runtime.default_context()
 	gr<|>eet()
 }
`, solves = PROBLEM)
}

@(test)
quick_fix_solves_the_error_of_the_compiler_about_reading_the_context :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

callback :: proc "contextless" () -> int {
	return context.user_index
}
`)
	defer stop_server(client)
	expect_diagnostics(client, `
package game

callback :: proc "contextless" () -> int {
	return <error: 'context' has not been defined within this scope|context|>.user_index
}
`)
	expect_quick_fix(client, TITLE, `
 package game
 
+import "base:runtime"
+
 callback :: proc "contextless" () -> int {
+	context = runtime.default_context()
 	return con<|>text.user_index
 }
`, solves = PROBLEM)
}

@(test)
quick_fix_adds_the_context_in_unfinished_code :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

greet :: proc() {}

callback :: proc "c" () {
	greet()
`)
	defer stop_server(client)
	expect_quick_fix(client, TITLE, `
 package game
 
+import "base:runtime"
+
 greet :: proc() {}
 
 callback :: proc "c" () {
+	context = runtime.default_context()
 	gr<|>eet()
`)
}
