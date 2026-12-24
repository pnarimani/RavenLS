package e2e_tests

import "core:testing"

@(test)
parameters_are_extracted_and_deleted_across_files_on_disk_and_unsaved_text :: proc(t: ^testing.T) {
	expect_refactoring(t, "Extract parameter", name = "multiplier", diff = `
=== game/damage.odin
 package game

-damage :: proc(base: int) -> int {
-	return base * <sel|2|>
+damage :: proc(base: int, multiplier: int) -> int {
+	return base * multiplier
 }
=== main.odin
 package main

 import "game"

 main :: proc() {
-	_ = game.damage(10)
+	_ = game.damage(10, 2)
 }
`, is_indexed = true)
	expect_refactoring(t, "Delete parameter", `
=== game/damage.odin
 package game

-damage :: proc(base: int, <|>bonus: int) -> int {
+damage :: proc(base: int) -> int {
 	return base
 }
=== main.odin
 package main

 import "game"

 main :: proc() {
-	_ = game.damage(10, 2)
+	_ = game.damage(10)
 }
`, is_indexed = true)
	expect_refused_refactoring(t, "Delete parameter", "'base' is still used", `
package game

damage :: proc(<|>base: int) -> int {
	return base
}
`, is_indexed = true)
}
