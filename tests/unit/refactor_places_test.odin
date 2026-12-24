package unit_tests

import "core:testing"

@(test)
refactorings_type_a_value_by_the_parameter_that_is_named :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 f :: proc(a: f32 = 1, b: u8 = 2) {}

 run :: proc() {
-	f(b = <sel|7|>)
+	value: u8 = 7
+	f(b = value)
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 f :: proc(a: f32 = 1, b: u8 = 2) {}

 run :: proc() {
-	n<|>: u8 = 7
-	f(b = n)
+	f(b = 7)
 }
`)
}

@(test)
refactorings_give_a_comparison_the_boolean_of_its_place :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 BOOL :: distinct b32

 f :: proc(b: BOOL) {}

 run :: proc(x: int) {
-	f(<sel|x == 3|>)
+	condition: BOOL = x == 3
+	f(condition)
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game

 check :: proc(x: int) -> b8 {
-	return <sel|x == 3|>
+	condition: b8 = x == 3
+	return condition
 }
`)
}

@(test)
refactorings_let_a_length_be_unsigned_where_the_place_is :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(s: []int) -> uint {
-	x: uint = <sel|len(s)|> + 1
+	count: uint = len(s)
+	x: uint = count + 1
 	return x
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 run :: proc(s: []int) -> uint {
-	x<|>: uint = len(s)
-	return x
+	return len(s)
 }
`)
}

@(test)
inline_variable_keeps_the_type_that_chooses_one_of_a_group :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game

 narrow :: proc(x, y: f32) {}
 wide :: proc(x, y: f64) {}
 power :: proc{wide, narrow}

 run :: proc() {
-	n<|>: f32 = 2
-	power(n, 0.5)
+	power(f32(2), 0.5)
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 narrow :: proc(x: f32) {}
 wide :: proc(x: f64) {}
 take :: proc{narrow, wide}

 run :: proc() {
-	x<|> := 2.5
-	take(x)
+	take(2.5)
 }
`)
}

@(test)
inline_variable_keeps_the_type_that_a_generic_procedure_binds :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game

 size :: proc(x: $T) -> int { return size_of(T) }

 run :: proc() -> int {
-	n<|>: u8 = 3
-	return size(n)
+	return size(u8(3))
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 size :: proc(x: $T) -> int { return size_of(T) }

 run :: proc() -> int {
-	n<|> := 3
-	return size(n)
+	return size(3)
 }
`)
}

@(test)
inline_variable_keeps_the_type_of_a_typed_constant_in_another_file :: proc(t: ^testing.T) {
	expect_refactoring(t, "Inline constant", `
=== game/size.odin
 package game

 size :: proc(x: $T) -> int { return size_of(T) }

-LIMIT<|>: u8 : 3
=== game/run.odin
 package game

 run :: proc() -> int {
-	return size(LIMIT)
+	return size(u8(3))
 }
`, is_indexed = true)
}

@(test)
inline_variable_keeps_a_loaded_file_in_its_folder :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, "Inline constant", "reads relative to the folder", `
=== game/data.odin
package game

DA<|>TA :: #load("hello.txt", string)
=== other/use.odin
package other

import "../game"

run :: proc() -> string {
	return game.DATA
}
`, is_indexed = true)
}
