package unit_tests

import "core:testing"

FILL :: "Fill missing struct fields"

@(test)
fill_fields_adds_the_fields_that_are_not_set :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Player :: struct { name: string, health, armor: int, alive: bool }
 
 spawn :: proc() {
-	player := Player{he<|>alth = 3}
+	player := Player{health = 3, name = "", armor = 0, alive = false}
 	_ = player
 }
`)
}
