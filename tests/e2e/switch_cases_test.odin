package e2e_tests

import "core:testing"

@(private = "file")
FILL :: "Fill missing switch cases"

@(private = "file")
PARTIAL :: "Add #partial to switch"

@(test)
an_incomplete_enum_switch_can_be_filled_or_marked_partial :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

Color :: enum { Red, Green, Blue }

run :: proc(color: Color) {
	switch color {
	case .Green:
	}
}
`)
	defer stop_server(client)
	expect_refactoring(client, FILL, `
 package game
 
 Color :: enum { Red, Green, Blue }
 
 run :: proc(color: Color) {
 	swi<|>tch color {
 	case .Green:
+	case .Red:
+	case .Blue:
 	}
 }
`)
	expect_refactoring(client, PARTIAL, `
 package game
 
 Color :: enum { Red, Green, Blue }
 
 run :: proc(color: Color) {
-	swi<|>tch color {
+	#partial switch color {
 	case .Green:
 	}
 }
`)
}

@(test)
filling_works_on_a_union_of_a_library_in_unfinished_code :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

import "core:encoding/json"

run :: proc(value: json.Value) {
	switch v in value {
	case json.Integer:
	}
	if
}
`)
	defer stop_server(client)
	expect_refactoring(client, FILL, `
 package game
 
 import "core:encoding/json"
 
 run :: proc(value: json.Value) {
 	switch v in value {<|>
 	case json.Integer:
+	case json.Null:
+	case f64:
+	case bool:
+	case string:
+	case json.Array:
+	case json.Object:
 	}
 	if
 }
`)
}

@(test)
switch_actions_are_not_offered_on_an_unclosed_switch :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

Color :: enum { Red, Green }

run :: proc(color: Color) {
	switch color {
}
`)
	defer stop_server(client)
	code := `
package game

Color :: enum { Red, Green }

run :: proc(color: Color) {
	switch color {<|>
}
`
	expect_no_code_action(client, FILL, code)
	expect_no_code_action(client, PARTIAL, code)
}
