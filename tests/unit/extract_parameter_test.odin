package unit_tests

import "core:testing"

EXTRACT_PARAMETER :: "Extract parameter"

@(test)
extract_parameter_updates_every_call :: proc(t: ^testing.T) {
	expect_refactoring(t, title = "Extract parameter", name = "multiplier", diff = `
 package game

-damage :: proc(base: int) -> int {
-	return base * <sel|2|>
+damage :: proc(base: int, multiplier: int) -> int {
+	return base * multiplier
 }

 attack :: proc() -> int {
-	return damage(10)
+	return damage(10, 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_writes_the_arguments_of_each_call :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "doubled", diff = `
=== game/area.odin
 package game

 Box :: struct {
 	width: int,
 }

-area :: proc(width: int, height: int) -> int {
-	return <sel|width * 2|> + height
+area :: proc(width: int, height: int, doubled: int) -> int {
+	return doubled + height
 }

 run :: proc(size: Box, a, b: int) {
-	_ = area(size.width, 1)
-	_ = area(a + b, 2)
-	_ = area(height = 3, width = a)
+	_ = area(size.width, 1, size.width * 2)
+	_ = area(a + b, 2, (a + b) * 2)
+	_ = area(height = 3, width = a, doubled = a * 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_gives_an_untyped_constant_the_type_it_had :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "factor", diff = `
 package game

-scale :: proc(value: f32) -> f32 {
-	return value * <sel|2|>
+scale :: proc(value: f32, factor: f32) -> f32 {
+	return value * factor
 }

 run :: proc() {
-	_ = scale(1)
+	_ = scale(1, 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_passes_a_global_from_another_package_with_its_import :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "limit", diff = `
=== game/damage.odin
 package game

 LIMIT :: 10

-damage :: proc(base: int) -> int {
-	return min(base, <sel|LIMIT|>)
+damage :: proc(base: int, limit: int) -> int {
+	return min(base, limit)
 }
=== main.odin
 package main

 import "game"

 main :: proc() {
-	_ = game.damage(1)
+	_ = game.damage(1, game.LIMIT)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_goes_before_a_variadic_one_and_before_omitted_defaults :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "step", diff = `
 package game

-sum :: proc(rest: ..int) -> int {
-	return len(rest) + <sel|1|>
+sum :: proc(step: int, rest: ..int) -> int {
+	return len(rest) + step
 }

 run :: proc() {
-	_ = sum()
-	_ = sum(1, 2)
+	_ = sum(1)
+	_ = sum(1, 1, 2)
 }
`, is_indexed = true)
	expect_refactoring(t, EXTRACT_PARAMETER, name = "step", diff = `
 package game

-f :: proc(a: int, b := 2) -> int {
-	return a * b + <sel|7|>
+f :: proc(a: int, step: int, b := 2) -> int {
+	return a * b + step
 }

 run :: proc() {
-	_ = f(1) + f(1, 3) + f(a = 1, b = 4)
+	_ = f(1, 7) + f(1, 7, 3) + f(a = 1, b = 4, step = 7)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_replaces_every_equal_expression :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER + ", replace 2 occurrences", name = "twice", diff = `
 package game

-f :: proc(a: int) -> int {
-	x := <sel|a * 2|>
-	return x + a * 2
+f :: proc(a: int, twice: int) -> int {
+	x := twice
+	return x + twice
 }

 run :: proc() {
-	_ = f(3)
+	_ = f(3, 3 * 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_offers_a_default_value_for_a_constant :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER + " with a default value", name = "scale", diff = `
 package game

-f :: proc(a: f32) -> f32 {
-	return a * <sel|2|>
+f :: proc(a: f32, scale: f32 = 2) -> f32 {
+	return a * scale
 }

 run :: proc() {
 	_ = f(3)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_wraps_untyped_arguments_in_their_type :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "half", diff = `
 package game

-f :: proc(x: f32) -> f32 {
-	return <sel|x / 2|>
+f :: proc(x: f32, half: f32) -> f32 {
+	return half
 }

 run :: proc() {
-	_ = f(7)
+	_ = f(7, f32(7) / 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_what_cannot_be_evaluated_before_the_call :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "it uses the local 'y'", `
 package game

 f :: proc(a: int) -> int {
 	y := a
 	return <sel|y * 2|>
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "it calls 'next'", `
 package game

 next :: proc() -> int {
 	return 1
 }

 f :: proc(a: int) -> int {
 	return a + <sel|next()|>
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "it is only evaluated sometimes", `
 package game

 Box :: struct { x: int }

 f :: proc(p: ^Box) -> int {
 	if p == nil {
 		return 0
 	}
 	return <sel|p.x|>
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "'bump' is called in between", `
 package game

 count: int

 bump :: proc() {
 	count += 1
 }

 f :: proc() -> int {
 	bump()
 	return <sel|count|>
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "only a constant", `
 package game

 f :: proc() -> int {
 	N :: <sel|4|>
 	return N
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "'f' is used as a value", `
 package game

 f :: proc(a: int) -> int {
 	return a * <sel|2|>
 }

 run :: proc() {
 	g := f
 	_ = g(1)
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "'#procedure' means something else", `
 package game

 f :: proc() -> string {
 	return <sel|#procedure|>
 }
`, is_indexed = true)
}
