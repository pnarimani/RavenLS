package e2e_tests

import "core:testing"

@(test)
quick_fix_solves_the_error_of_the_compiler_about_using :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

Point :: struct { x, y: int }

sum :: proc(point: Point) -> int {
	using point
	return x + y
}
`)
	defer stop_server(client)
	expect_diagnostics(client, `
package game

Point :: struct { x, y: int }

sum :: proc(point: Point) -> int {
	<error: 'using' has been disallowed|using point|>
	return x + y
}
`)
	expect_quick_fix(client, "Enable 'using' statements in this file", `
+#+feature using-stmt
 package game
 
 Point :: struct { x, y: int }
 
 sum :: proc(point: Point) -> int {
 	us<|>ing point
 	return x + y
 }
`, solves = "'using' has been disallowed")
}

@(test)
rewrite_names_the_value_behind_using :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

Point :: struct { x, y: int }

sum :: proc(using point: Point) -> int { return x + y }
`)
	defer stop_server(client)
	expect_refactoring(client, "Replace 'using' with explicit names", `
 package game
 
 Point :: struct { x, y: int }
 
-sum :: proc(us<|>ing point: Point) -> int { return x + y }
+sum :: proc(point: Point) -> int { return point.x + point.y }
`)
}
