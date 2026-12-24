package unit_tests

import "core:testing"

DELETE_PARAMETER :: "Delete parameter"

@(test)
delete_parameter_removes_it_from_the_procedure_and_every_call :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
=== game/damage.odin
 package game

-damage :: proc(base: int, un<|>used: int) -> int {
+damage :: proc(base: int) -> int {
 	return base
 }

 attack :: proc() -> int {
-	return damage(10, 2) + damage(base = 1, unused = 2) + damage(unused = 3, base = 4)
+	return damage(10) + damage(base = 1) + damage(base = 4)
 }
=== main.odin
 package main

 import "game"

 main :: proc() {
-	_ = game.damage(1, 2)
+	_ = game.damage(1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_handles_every_place_in_the_list :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(<|>a: int, b: int) -> int {
+f :: proc(b: int) -> int {
 	return b
 }

 run :: proc() {
-	_ = f(1, 2)
+	_ = f(2)
 }
`, is_indexed = true)
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(a, <|>b, c: int) -> int {
+f :: proc(a, c: int) -> int {
 	return a + c
 }

 run :: proc() {
-	_ = f(1, 2, 3)
+	_ = f(1, 3)
 }
`, is_indexed = true)
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(a: int, <|>b: int = 2) -> int {
+f :: proc(a: int) -> int {
 	return a
 }

 run :: proc() {
-	_ = f(1) + f(1, 3) + f(b = 4, a = 1)
+	_ = f(1) + f(1) + f(a = 1)
 }
`, is_indexed = true)
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(<|>a: int) {}
+f :: proc() {}

 run :: proc() {
-	f(1)
+	f()
 }
`, is_indexed = true)
}

@(test)
delete_parameter_keeps_the_layout_of_lists_on_several_lines :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

 f :: proc(
 	a: int, // the first
-	<|>b: int, // the second
 	c: int,
 ) -> int {
 	return a + c
 }

 run :: proc() {
 	_ = f(
 		1,
-		2,
 		3,
 	)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_removes_all_values_of_a_variadic_one :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(a: int, <|>rest: ..int) -> int {
+f :: proc(a: int) -> int {
 	return a
 }

 run :: proc() {
 	values := []int{1}
-	_ = f(1) + f(1, 2, 3) + f(1, ..values) + f(a = 1, rest = values)
+	_ = values
+	_ = f(1) + f(1) + f(1) + f(a = 1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_removes_the_statement_that_only_discards_it :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(a: int, <|>b: int) -> int {
-	_ = b
+f :: proc(a: int) -> int {
 	return a
 }

 run :: proc() {
-	_ = f(1, 2)
+	_ = f(1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_refuses_a_parameter_that_is_used :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "'b' is still used, in main.odin:4", `
 package game

 f :: proc(a: int, <|>b: int) -> int {
 	return a + b
 }
`, is_indexed = true)
}

@(test)
delete_parameter_ignores_values_passed_to_itself :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(a: int, <|>b: int) -> int {
-	return a > 0 ? f(a - 1, b) : 0
+f :: proc(a: int) -> int {
+	return a > 0 ? f(a - 1) : 0
 }
`, is_indexed = true)
}

@(test)
delete_parameter_keeps_calls_passed_as_arguments :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(a: int, <|>b: int) -> int {
+f :: proc(a: int) -> int {
 	return a
 }

 next :: proc() -> int {
 	return 1
 }

 run :: proc() {
-	x := f(1, next())
+	_ = next()
+	x := f(1)
 	_ = x
 }
`, is_indexed = true)
}

@(test)
delete_parameter_refuses_effects_that_cannot_be_kept :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "'next()' has effects and is only evaluated sometimes", `
 package game

 f :: proc(a: int, <|>b: int) -> int {
 	return a
 }

 next :: proc() -> int {
 	return 1
 }

 run :: proc(c: bool) {
 	_ = c && f(1, next()) > 0
 }
`, is_indexed = true)
	expect_refused_refactoring(t, DELETE_PARAMETER, "'next()' has effects and code before it", `
 package game

 f :: proc(a: int, <|>b: int) -> int {
 	return a
 }

 next :: proc() -> int {
 	return 1
 }

 run :: proc() {
 	_ = f(next(), next())
 }
`, is_indexed = true)
}

@(test)
delete_parameter_keeps_a_variable_that_loses_its_last_use :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(a: int, <|>b: int) -> int {
+f :: proc(a: int) -> int {
 	return a
 }

 run :: proc() {
 	extra := 2
-	_ = f(1, extra)
+	_ = extra
+	_ = f(1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_removes_an_import_that_nobody_uses_after_that :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
=== shared/limits.odin
 package shared

 LIMIT :: 10
=== game/damage.odin
 package game

-damage :: proc(base: int, <|>limit: int) -> int {
+damage :: proc(base: int) -> int {
 	return base
 }
=== main.odin
 package main

 import "game"
-import "shared"

 main :: proc() {
-	_ = game.damage(1, shared.LIMIT)
+	_ = game.damage(1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_refuses_a_procedure_used_as_a_value :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "'f' is used as a value in main.odin:8", `
 package game

 f :: proc(a: int, <|>b: int) -> int {
 	return a
 }

 run :: proc() {
 	callback := f
 	_ = callback(1, 2)
 }
`, is_indexed = true)
	expect_refused_refactoring(t, DELETE_PARAMETER, "the program starts in 'main'", `
 package game

 main :: proc(<|>a: int) {}
`, is_indexed = true)
	expect_refused_refactoring(t, DELETE_PARAMETER, "'f' has the attribute 'export'", `
 package game

 @(export)
 f :: proc "c" (<|>a: i32) {}
`, is_indexed = true)
}

@(test)
delete_parameter_changes_calls_through_an_alias_and_a_group :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-one :: proc(a: int, <|>b: int) -> int {
+one :: proc(a: int) -> int {
 	return a
 }

 two :: proc(a: f32, b: int) -> f32 {
 	return a
 }

 pick :: proc{one, two}

 other :: one

 run :: proc() {
-	_ = pick(1, 2)
+	_ = pick(1)
 	_ = pick(f32(1), 2)
-	_ = other(3, 4)
+	_ = other(3)
 }
`, is_indexed = true)
}
