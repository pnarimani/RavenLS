package e2e_tests

import "core:testing"

@(private = "file")
FILL :: "Fill missing struct fields"

@(test)
filling_adds_the_missing_fields_of_a_struct :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

Color :: enum { Red, Green }
Player :: struct { name: string, color: Color, health: int }

run :: proc() {
	player := Player{health = 3}
	_ = player
}
`)
	defer stop_server(client)
	expect_refactoring(client, FILL, `
 package game
 
 Color :: enum { Red, Green }
 Player :: struct { name: string, color: Color, health: int }
 
 run :: proc() {
-	player := Player{he<|>alth = 3}
+	player := Player{health = 3, name = "", color = .Red}
 	_ = player
 }
`)
}

@(test)
filling_works_on_a_struct_of_a_library_in_unfinished_code :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

import "core:mem"

run :: proc() {
	arena := mem.Arena{}
	if
}
`)
	defer stop_server(client)
	expect_refactoring(client, FILL, `
 package game
 
 import "core:mem"
 
 run :: proc() {
-	arena := mem.Arena{<|>}
+	arena := mem.Arena{
+		data = nil,
+		offset = 0,
+		peak_used = 0,
+		temp_count = 0,
+	}
 	if
 }
`)
}

@(test)
filling_is_not_offered_while_the_literal_is_being_typed :: proc(t: ^testing.T) {
	client := start_server(t, `
package game

Point :: struct { x, y: int }

run :: proc() {
	point := Point{x = 
}
`)
	defer stop_server(client)
	expect_no_code_action(client, FILL, `
package game

Point :: struct { x, y: int }

run :: proc() {
	point := Point{x = <|>
}
`)
}
