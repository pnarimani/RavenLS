package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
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

@(test)
extract_parameter_changes_every_variant_for_the_targets :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "mode", diff = `
=== game/io_linux.odin
 package game

-open :: proc(flags: int) -> int {
-	return flags + <sel|1|>
+open :: proc(flags: int, mode: int) -> int {
+	return flags + mode
 }
=== game/io_windows.odin
 package game

-open :: proc(flags: int) -> int {
+open :: proc(flags: int, mode: int) -> int {
 	return flags
 }
=== game/io_darwin.odin
 package game

-open :: proc(flags: int) -> int {
+open :: proc(flags: int, mode: int) -> int {
 	return flags
 }
=== game/use.odin
 package game

 run :: proc() {
-	_ = open(2)
+	_ = open(2, 1)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_passes_the_arguments_of_generic_calls :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "last", diff = `
 package game

-f :: proc(values: []$T) -> T {
-	return values[<sel|len(values) - 1|>]
+f :: proc(values: []$T, last: int) -> T {
+	return values[last]
 }

 run :: proc(items: []f32) {
-	_ = f(items)
+	_ = f(items, len(items) - 1)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_uses_the_default_of_an_omitted_argument :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "size", diff = `
 package game

 SIZE :: 4

-f :: proc(n: int = SIZE) -> int {
-	return <sel|n * 2|>
+f :: proc(size: int, n: int = SIZE) -> int {
+	return size
 }

 run :: proc() {
-	_ = f()
-	_ = f(n = 3)
+	_ = f(SIZE * 2)
+	_ = f(n = 3, size = 3 * 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_arguments_that_cannot_be_evaluated_twice :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "'next()' would be evaluated twice", `
 package game

 next :: proc() -> int {
 	return 1
 }

 f :: proc(a: int) -> int {
 	return a + <sel|a * 2|>
 }

 run :: proc() {
 	_ = f(next())
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "would be called after", `
 package game

 count: int

 next :: proc() -> int {
 	count += 1
 	return count
 }

 f :: proc(a: int, rest: ..int) -> int {
 	return <sel|count|>
 }

 run :: proc() {
 	_ = f(1, next())
 }
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_to_read_a_local_again_after_a_call_that_can_change_it :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "'modify' may change what 'x' reads", `
 package game

 modify :: proc(p: ^int) -> int {
 	p^ += 1
 	return p^
 }

 f :: proc(a, b: int) -> int {
 	return <sel|a * 2|> + b
 }

 run :: proc() {
 	x := 1
 	_ = f(x, modify(&x))
 }
`, is_indexed = true)
}

@(test)
extract_parameter_checks_the_calls_of_every_procedure_in_a_when :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "'modify' may change what 'x' reads", `
 package game

 modify :: proc(p: ^int) -> int {
 	p^ += 1
 	return p^
 }

 f :: proc(a, b: int) -> int {
 	return <sel|a * 2|> + b
 }

 when true {
 	first :: proc() {
 		_ = f(1, 2)
 	}

 	second :: proc() {
 		x := 1
 		_ = f(x, modify(&x))
 	}
 }
`, is_indexed = true)
}

@(test)
extract_parameter_reads_a_local_again_when_no_call_can_change_it :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "twice", diff = `
 package game

 modify :: proc(p: ^int) -> int {
 	p^ += 1
 	return p^
 }

-f :: proc(a, b: int) -> int {
-	return <sel|a * 2|> + b
+f :: proc(a, b: int, twice: int) -> int {
+	return twice + b
 }

 run :: proc() {
 	x, y := 1, 2
-	_ = f(x, modify(&y))
+	_ = f(x, modify(&y), x * 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_to_replace_a_later_value_of_a_call_with_the_default :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "the argument of 'c' is one of several values", `
 package game

 pair :: proc() -> (int, int) {
 	return 3, 4
 }

 f :: proc(a: int, b: int = 1, c: int = 2) -> int {
 	return a + b + <sel|c * 10|>
 }

 run :: proc() {
 	_ = f(0, pair())
 }
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_to_move_a_value_in_front_of_a_guard_in_its_statement :: proc(t: ^testing.T) {
	CASES := []string {
		"return check(n) or_return + <sel|total / n|>, true",
		"values: [8]int\n\tvalues[<sel|total / n|>] = check(n) or_return\n\treturn values[0], true",
	}
	for body in CASES {
		source := strings.concatenate({"package game\n\ncheck :: proc(n: int) -> (int, bool) {\n\treturn n, n != 0\n}\n\nf :: proc(total, n: int) -> (result: int, ok: bool) {\n\t", body, "\n}\n\nrun :: proc(n: int) {\n\t_, _ = f(10, n)\n}\n"}, context.temp_allocator)
		expect_refused_refactoring(t, EXTRACT_PARAMETER, "it is only evaluated sometimes", source, is_indexed = true)
	}
}

@(test)
extract_parameter_moves_a_value_that_is_computed_before_the_guard_around_it :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "share", diff = `
 package game

 check :: proc(n: int) -> (int, bool) {
 	return n, n != 0
 }

-f :: proc(total, n: int) -> (result: int, ok: bool) {
-	return check(<sel|total / n|>) or_return, true
+f :: proc(total, n: int, share: int) -> (result: int, ok: bool) {
+	return check(share) or_return, true
 }

 run :: proc() {
-	_, _ = f(10, 2)
+	_, _ = f(10, 2, 10 / 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_variants_with_another_type_for_a_used_parameter :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "another variant of 'open' has another type for 'fd'", `
=== game/io_darwin.odin
 package game

 open :: proc(fd: i32) -> i32 {
 	return <sel|fd + 1|>
 }
=== game/io_linux.odin
 package game

 open :: proc(fd: i32) -> i32 {
 	return fd
 }
=== game/io_windows.odin
 package game

 open :: proc(fd: uintptr) -> i32 {
 	return i32(fd)
 }
=== game/use.odin
 package game

 run :: proc() {
 	_ = open(3)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_accepts_variants_that_differ_in_an_unused_parameter :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "next", diff = `
=== game/io_darwin.odin
 package game

-open :: proc(fd: i32, flags: i32) -> i32 {
-	return <sel|fd + 1|>
+open :: proc(fd: i32, flags: i32, next: i32) -> i32 {
+	return next
 }
=== game/io_linux.odin
 package game

-open :: proc(fd: i32, flags: i32) -> i32 {
+open :: proc(fd: i32, flags: i32, next: i32) -> i32 {
 	return fd
 }
=== game/io_windows.odin
 package game

-open :: proc(fd: i32, flags: u32) -> i32 {
+open :: proc(fd: i32, flags: u32, next: i32) -> i32 {
 	return fd
 }
=== game/use.odin
 package game

 run :: proc() {
-	_ = open(3, 0)
+	_ = open(3, 0, i32(3) + 1)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_accepts_variants_with_other_defaults_that_every_call_replaces :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "next", diff = `
=== game/io_darwin.odin
 package game

-open :: proc(size := 512) -> int {
-	return <sel|size + 1|>
+open :: proc(size := 512, next: int) -> int {
+	return next
 }
=== game/io_linux.odin
 package game

-open :: proc(size := 4096) -> int {
+open :: proc(size := 4096, next: int) -> int {
 	return size
 }
=== game/io_windows.odin
 package game

-open :: proc(size := 4096) -> int {
+open :: proc(size := 4096, next: int) -> int {
 	return size
 }
=== game/use.odin
 package game

 run :: proc() {
-	_ = open(8)
+	_ = open(8, 8 + 1)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_values_that_need_a_constant :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "a constant can only be indexed with a constant", `
 package game

 TABLE :: [3]int{1, 2, 3}

 f :: proc() -> int {
 	return TABLE[<sel|2|>]
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "cases of a switch", `
 package game

 f :: proc(a: int) -> int {
 	switch a {
 	case <sel|1|>:
 		return 1
 	}
 	return 0
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "computed differently", `
 package game

 f :: proc() -> f32 {
 	x: f32 = <sel|7|> / 2
 	return x
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "only a constant", `
 package game

 make_array :: proc($N: int) -> [N]int {
 	return {}
 }

 f :: proc() -> int {
 	a := make_array(<sel|3|>)
 	return len(a)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_names_that_using_brings :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "'width' is brought by 'using'", `
#+feature using-stmt
 package game

 Box :: struct { width: int }

 f :: proc(using box: ^Box, times: int) -> int {
 	return <sel|width * times|>
 }
`, is_indexed = true)
}

@(test)
extract_parameter_keeps_byte_order_marks_and_counts_columns_as_the_editor_does :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "größe", diff = "\n \ufeffpackage game\r\n \r\n-f :: proc(é: string) -> int {\r\n-\treturn len(\"äöü🙂\") + len(é) + <sel|3 * 4|>\r\n+f :: proc(é: string, größe: int) -> int {\r\n+\treturn len(\"äöü🙂\") + len(é) + größe\r\n }\r\n \r\n run :: proc() {\r\n-\t/* 🙂 */ _ = f(\"🙂\")\r\n+\t/* 🙂 */ _ = f(\"🙂\", 3 * 4)\r\n }\r\n", is_indexed = true)
}

@(test)
extract_parameter_goes_behind_a_typeid :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "size", diff = `
 package game

-f :: proc(id: typeid) -> int {
-	_ = id
-	return <sel|4 * 2|>
+f :: proc(id: typeid, size: int) -> int {
+	_ = id
+	return size
 }

 run :: proc() {
-	_ = f(int)
+	_ = f(int, 4 * 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_does_not_read_a_default_of_another_file_after_a_call :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "'bump' may change what 'G' reads", `
=== game/a.odin
 package game

 G: int

 open :: proc(width := G, other := 0) -> int {
 	return <sel|width * 2|> + other
 }
=== game/b.odin
 package game

 bump :: proc() -> int {
 	G += 1
 	return G
 }

 run :: proc() {
 	_ = open(other = bump())
 }
`, is_indexed = true)
}

@(test)
extract_parameter_does_not_read_a_default_of_this_file_after_a_call :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "'bump' may change what 'G' reads", `
 package game

 G: int

 open :: proc(width := G, other := 0) -> int {
 	return <sel|width * 2|> + other
 }

 bump :: proc() -> int {
 	G += 1
 	return G
 }

 run :: proc() {
 	_ = open(other = bump())
 }
`, is_indexed = true)
}

@(test)
extract_parameter_writes_the_default_of_another_parameter_for_a_call_that_leaves_it_out :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "doubled", diff = `
=== game/a.odin
 package game

 LIMIT :: 4

-open :: proc(other: int, width := LIMIT) -> int {
-	return <sel|width * 2|> + other
+open :: proc(other: int, doubled: int, width := LIMIT) -> int {
+	return doubled + other
 }
=== game/b.odin
 package game

 bump :: proc() -> int { return 1 }

 run :: proc() {
-	_ = open(bump())
+	_ = open(bump(), LIMIT * 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_copies_a_unary_argument_that_stands_late_in_its_file :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "doubled", diff = `
 package game

-f :: proc(n: int) -> int { return <sel|n * 2|> }
+f :: proc(n: int, doubled: int) -> int { return doubled }

 run :: proc() {
 	x := 1
-	_ = f(-x)
+	_ = f(-x, -x * 2)
 }
`, is_indexed = true)
	expect_refactoring(t, EXTRACT_PARAMETER, name = "found", diff = `
 package game

-f :: proc(p: ^int) -> bool { return <sel|p != nil|> }
+f :: proc(p: ^int, found: bool) -> bool { return found }

 run :: proc() {
 	x := 1
-	_ = f(&x)
+	_ = f(&x, &x != nil)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_keeps_a_sign_apart_from_the_operator_before_it :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "total", diff = `
 package game

-f :: proc(n: int) -> int { return <sel|1+n|> }
+f :: proc(n: int, total: int) -> int { return total }

 run :: proc() {
 	x := 1
-	_ = f(+x)
+	_ = f(+x, 1+(+x))
 }
`, is_indexed = true)
	expect_refactoring(t, EXTRACT_PARAMETER, name = "rest", diff = `
 package game

-f :: proc(n: int) -> int { return <sel|1-n|> }
+f :: proc(n: int, rest: int) -> int { return rest }

 run :: proc() {
 	x := 1
-	_ = f(-x*2)
+	_ = f(-x*2, 1-(-x*2))
 }
`, is_indexed = true)
}

@(test)
extract_parameter_does_not_write_an_argument_twice_that_calls_the_procedure_itself :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "an argument that would be written twice calls the procedure itself", `
 package game

 f :: proc(then: proc()) -> bool {
 	return <sel|then == nil|>
 }

 run :: proc() {
 	_ = f(proc() { _ = f(nil) })
 }
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_a_value_that_calls_the_procedure_itself :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "the expression calls the procedure itself", `
 package game

 Handler :: struct { run: proc() }

 f :: proc() -> int {
 	handler := <sel|Handler{proc() { _ = f() }}|>
 	_ = handler
 	return 1
 }
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_every_other_use_of_the_procedure_in_the_value :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "it calls 'f', which would be called before the other arguments", `
 package game

 f :: proc(n: int) -> int {
 	if n > 0 {
 		rest := <sel|f(n - 1)|>
 		_ = rest
 	}
 	return n
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "'f' is used as a value", `
 package game

 Handler :: struct { run: proc() -> int }

 f :: proc() -> int {
 	handler := <sel|Handler{f}|>
 	_ = handler
 	return 1
 }
`, is_indexed = true)
	expect_refused_refactoring(t, EXTRACT_PARAMETER + ", replace 2 occurrences", "the expression calls the procedure itself", `
 package game

 Handler :: struct { run: proc() }

 f :: proc() -> int {
 	first := <sel|Handler{proc() { _ = f() }}|>
 	second := Handler{proc() { _ = f() }}
 	_, _ = first, second
 	return 1
 }
`, is_indexed = true)
}

@(test)
extract_parameter_takes_the_type_from_the_place_of_the_value :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "amount", diff = `
 package game

-f :: proc(x: u32) -> u32 { return x << <sel|2|> }
+f :: proc(x: u32, amount: uint) -> u32 { return x << amount }

 run :: proc() {
-	_ = f(1)
+	_ = f(1, 2)
 }
`, is_indexed = true)
	expect_refactoring(t, EXTRACT_PARAMETER, name = "factor", diff = `
 package game

 Meters :: distinct f32

-f :: proc(x: Meters) -> Meters { return x * <sel|2|> }
+f :: proc(x: Meters, factor: Meters) -> Meters { return x * factor }

 run :: proc() {
-	_ = f(1)
+	_ = f(1, 2)
 }
`, is_indexed = true)
	expect_refactoring(t, EXTRACT_PARAMETER, name = "limit", diff = `
 package game

-f :: proc(x: u8) -> bool { return 0 < x && x < <sel|10|> }
+f :: proc(x: u8, limit: u8) -> bool { return 0 < x && x < limit }

 run :: proc() {
-	_ = f(1)
+	_ = f(1, 10)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_keeps_a_shift_amount_unsigned_wherever_it_is_written :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "amount", diff = `
 package game

 SHIFT :: 2

-f :: proc(x: u32) -> u32 { return x << (<sel|SHIFT|>) }
+f :: proc(x: u32, amount: uint) -> u32 { return x << (amount) }

 run :: proc() {
-	_ = f(1)
+	_ = f(1, SHIFT)
 }
`, is_indexed = true)
	expect_refactoring(t, EXTRACT_PARAMETER + " with a default value", name = "amount", diff = `
 package game

-f :: proc(x: u32) -> u32 { return x << <sel|2|> }
+f :: proc(x: u32, amount: uint = 2) -> u32 { return x << amount }
`, is_indexed = true)
	expect_no_code_action(t, EXTRACT_PARAMETER + ", replace 2 occurrences", `
 package game

 f :: proc(x: u32) -> u32 {
 	count := 2
 	_ = count
 	return x << <sel|2|>
 }
`)
}

@(test)
extract_parameter_renames_the_new_name_below_a_call_on_several_lines :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "step", diff = `
 package game

 run :: proc() {
 	_ = f(
 		3,
+		10,
 	)
 }

-f :: proc(n: int) -> int {
+f :: proc(n: int, step: int) -> int {
 	total := n
-	total += <sel|10|>
+	total += step
 	return total
 }
`, is_indexed = true)
}

@(test)
extract_parameter_renames_the_new_name_after_a_recursive_call_on_the_line :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "step", diff = `
 package game

-f :: proc(n: int) -> int {
-	return f(n - 1) + <sel|10|>
+f :: proc(n: int, step: int) -> int {
+	return f(n - 1, 10) + step
 }

 run :: proc() {
-	_ = f(3)
+	_ = f(3, 10)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_renames_the_new_name_below_a_call_through_an_alias :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "step", diff = `
 package game

 g :: f

 run :: proc() {
 	_ = g(
 		3,
+		10,
 	)
 }

-f :: proc(n: int) -> int {
+f :: proc(n: int, step: int) -> int {
 	total := n
-	total += <sel|10|>
+	total += step
 	return total
 }
`, is_indexed = true)
}

@(test)
extract_parameter_renames_the_new_name_for_an_editor_that_cannot_resolve :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.with_index(testkit.default_options())
	options.eager_code_actions = true
	options.odin_root = testkit.fixture_root()
	files, _ := testkit.parse_project("package game\n\nrun :: proc() {\n\t_ = f(\n\t\t3,\n\t)\n}\n\nf :: proc(n: int) -> int {\n\ttotal := n\n\ttotal += 10\n\treturn total\n}\n")
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	testkit.wait_for_index(client)
	expect_refactoring(client, EXTRACT_PARAMETER, name = "step", diff = `
 package game

 run :: proc() {
 	_ = f(
 		3,
+		10,
 	)
 }

-f :: proc(n: int) -> int {
+f :: proc(n: int, step: int) -> int {
 	total := n
-	total += <sel|10|>
+	total += step
 	return total
 }
`)
}

@(test)
extract_parameter_refuses_to_take_code_that_is_received_as_text :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "'check' receives the code", `
package game

check :: proc(condition: bool, message := #caller_expression(condition)) {}

f :: proc(x: int) {
	check(<sel|x > 0|>)
}

run :: proc() {
	f(1)
}
`, is_indexed = true)
}

@(test)
extract_parameter_takes_code_out_of_an_assertion :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "positive", diff = `
 package game

-f :: proc(x: int) {
-	assert(<sel|x > 0|>)
+f :: proc(x: int, positive: bool) {
+	assert(positive)
 }

 run :: proc() {
-	f(1)
+	f(1, 1 > 0)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_to_change_a_call_that_is_received_as_text :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "'check' receives the code", `
package game

check :: proc(value: int, code := #caller_expression(value)) {}

f :: proc(n: int) -> int {
	return n + <sel|10|>
}

run :: proc() {
	check(f(1))
}
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_a_constant_that_does_not_fit_after_subtracting :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "would not compile", `
package game

f :: proc(n: uint) -> uint {
	if n == 0 {
		return 0
	}
	return <sel|n - 1|>
}

run :: proc() {
	_ = f(0)
}
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_a_constant_that_does_not_fit_after_adding :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "would not compile", `
package game

f :: proc(a: u8) -> u8 {
	return <sel|a + 200|>
}

run :: proc() {
	_ = f(100)
}
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_a_division_by_a_constant_zero :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "would not compile", `
package game

f :: proc(n, d: int) -> int {
	return <sel|n % d|>
}

run :: proc() {
	_ = f(1, 0)
}
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_a_constant_index_out_of_range :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "would not compile", `
package game

TABLE :: [3]int{1, 2, 3}

f :: proc(i: int) -> int {
	return <sel|TABLE[i]|>
}

run :: proc() {
	_ = f(5)
}
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_constant_slice_bounds_out_of_range :: proc(t: ^testing.T) {
	CASES := [][2]string {
		{"f :: proc(s: string, n: int) -> int {\n\treturn <sel|len(s[n:])|>\n}", "f(\"ab\", 10)"},
		{"f :: proc(s: []int, n: int) -> int {\n\treturn <sel|len(s[n:])|>\n}", "f(values[:], -1)"},
		{"f :: proc(s: []int, a, b: int) -> int {\n\treturn <sel|len(s[a:b])|>\n}", "f(values[:], 3, 1)"},
		{"f :: proc(n: int) -> int {\n\treturn <sel|len(values[:n])|>\n}", "f(4)"},
		{"f :: proc(a: ^[3]int, n: int) -> int {\n\treturn <sel|len(a[n:])|>\n}", "f(&values, 5)"},
		{"f :: proc(a: ^[3]int, n: int) -> int {\n\treturn <sel|a[n]|>\n}", "f(&values, 5)"},
	}
	for entry in CASES {
		source := strings.concatenate({"package game\n\nvalues: [3]int\n\n", entry[0], "\n\nrun :: proc() {\n\t_ = ", entry[1], "\n}\n"}, context.temp_allocator)
		expect_refused_refactoring(t, EXTRACT_PARAMETER, "would not compile", source, is_indexed = true)
	}
}

@(test)
extract_parameter_writes_slice_bounds_that_compile :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "count", diff = `
 package game

-f :: proc(s: []int, p: [^]int, t: string, a, b: int) -> int {
-	return <sel|len(s[a:]) + len(p[b:2]) + len(t[a:])|>
+f :: proc(s: []int, p: [^]int, t: string, a, b: int, count: int) -> int {
+	return count
 }

 run :: proc(s: []int, p: [^]int, t: string) {
-	_ = f(s, p, t, 10, -1)
-	_ = f(s, p, "ab", 2, -1)
+	_ = f(s, p, t, 10, -1, len(s[10:]) + len(p[-1:2]) + len(t[10:]))
+	_ = f(s, p, "ab", 2, -1, len(s[2:]) + len(p[-1:2]) + len("ab"[2:]))
 }
`, is_indexed = true)
}

@(test)
extract_parameter_writes_constants_that_still_fit :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "below", diff = `
 package game

-f :: proc(n: uint) -> uint {
-	return <sel|n - 1|>
+f :: proc(n: uint, below: uint) -> uint {
+	return below
 }

 run :: proc() {
-	_ = f(3)
+	_ = f(3, uint(3) - 1)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_passes_a_nil_pointer_on :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "missing", diff = `
 package game

-f :: proc(p: ^int) -> bool {
-	return <sel|p == nil|>
+f :: proc(p: ^int, missing: bool) -> bool {
+	return missing
 }

 run :: proc() {
-	_ = f(nil)
+	_ = f(nil, (^int)(nil) == nil)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_passes_a_nil_slice_on :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "missing", diff = `
 package game

-f :: proc(p: []int) -> bool {
-	return <sel|p == nil|>
+f :: proc(p: []int, missing: bool) -> bool {
+	return missing
 }

 run :: proc() {
-	_ = f(nil)
+	_ = f(nil, []int(nil) == nil)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_passes_a_nil_multi_pointer_on :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "missing", diff = `
 package game

-f :: proc(p: [^]u8) -> bool {
-	return <sel|p == nil|>
+f :: proc(p: [^]u8, missing: bool) -> bool {
+	return missing
 }

 run :: proc() {
-	_ = f(nil)
+	_ = f(nil, ([^]u8)(nil) == nil)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_passes_a_nil_procedure_on :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "missing", diff = `
 package game

-f :: proc(p: proc()) -> bool {
-	return <sel|p == nil|>
+f :: proc(p: proc(), missing: bool) -> bool {
+	return missing
 }

 run :: proc() {
-	_ = f(nil)
+	_ = f(nil, (proc())(nil) == nil)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_passes_a_nil_default_on :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "missing", diff = `
 package game

 Table :: map[string]int

-f :: proc(table: Table = nil) -> bool {
-	return <sel|table == nil|>
+f :: proc(missing: bool, table: Table = nil) -> bool {
+	return missing
 }

 run :: proc() {
-	_ = f()
+	_ = f(map[string]int(nil) == nil)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_picks_a_name_that_is_free_in_every_variant :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, `
 package game

 when ODIN_OS != .Darwin {
-	f :: proc(a: int) -> (r: int) {
-		return <sel|a * 2|>
+	f :: proc(a: int, product2: int) -> (r: int) {
+		return product2
 	}
 } else {
-	f :: proc(a: int) -> (product: int) {
+	f :: proc(a: int, product2: int) -> (product: int) {
 		return a
 	}
 }

 run :: proc() {
-	_ = f(1)
+	_ = f(1, 1 * 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_picks_a_name_that_is_free_in_the_variant_of_another_file :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, `
=== game/scale.odin
 package game

 run :: proc() {
-	_ = f(1)
+	_ = f(1, 1 * 2)
 }

=== game/f_windows.odin
 package game

-f :: proc(a: int) -> int {
+f :: proc(a: int, product2: int) -> int {
 	product := a
 	return product
 }

=== game/f_other.odin
 #+build !windows
 package game

-f :: proc(a: int) -> int {
-	return <sel|a * 2|>
+f :: proc(a: int, product2: int) -> int {
+	return product2
 }
`, is_indexed = true)
}

@(test)
extract_parameter_replaces_all_around_a_procedure_literal :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER + ", replace 2 occurrences", name = "count", diff = `
 package game

-f :: proc() -> int {
-	x := <sel|7|>
+f :: proc(count: int) -> int {
+	x := count
 	g := proc() -> int { return 7 }
-	return x + g() + 7
+	return x + g() + count
 }

 run :: proc() {
-	_ = f()
+	_ = f(7)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_replaces_all_around_a_place_for_a_constant :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER + ", replace 2 occurrences", name = "count", diff = `
 package game

-f :: proc() -> int {
+f :: proc(count: int) -> int {
 	a: [7]int
-	return <sel|7|> + len(a) + 7
+	return count + len(a) + count
 }

 run :: proc() {
-	_ = f()
+	_ = f(7)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_replaces_all_around_code_that_is_received_as_text :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER + ", replace 2 occurrences", name = "twice", diff = `
 package game

 check :: proc(value: int, code := #caller_expression(value)) {}

-f :: proc(x: int) -> int {
+f :: proc(x: int, twice: int) -> int {
 	check(x * 2)
-	return <sel|x * 2|> + x * 2
+	return twice + twice
 }

 run :: proc() {
-	_ = f(3)
+	_ = f(3, 3 * 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_replaces_all_that_still_have_the_same_value :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER + ", replace 2 occurrences", name = "twice", diff = `
 package game

 g := 1

-f :: proc() -> int {
-	x := <sel|g * 2|>
-	y := g * 2
+f :: proc(twice: int) -> int {
+	x := twice
+	y := twice
 	g = 5
 	return x + y + g * 2
 }

 run :: proc() {
-	_ = f()
+	_ = f(g * 2)
 }
`, is_indexed = true)
}

@(test)
extract_parameter_renames_the_new_name_when_the_value_has_several_lines :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "step", diff = `
 package game

 run :: proc() {
-	_ = f(1)
+	_ = f(1, 10 +
+		20)
 }

-f :: proc(n: int) -> int {
+f :: proc(n: int, step: int) -> int {
 	total := n
-	total += <sel|10 +
-		20|>
+	total += step
 	return total
 }
`, is_indexed = true)
}

@(test)
extract_parameter_renames_the_new_name_below_calls_on_several_lines :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "step", diff = `
 package game

 pair :: proc() -> (int, int) {
 	return 1, 2
 }

 run :: proc() {
 	_ = f(
 		1,
 		2,
+		1 * 2,
 	)
 	_ = f(1,
-		2)
+		2, 1 * 2)
 	_ = f(3 +
-		4, 5)
+		4, 5, (3 +
+		4) * 2)
 	_ = f(
-		6, 7)
+		6, 7, 6 * 2)
 }

-f :: proc(a: int, b: int) -> int {
+f :: proc(a: int, b: int, step: int) -> int {
 	total := b
-	total += <sel|a * 2|>
+	total += step
 	return total
 }
`, is_indexed = true)
	expect_refactoring(t, EXTRACT_PARAMETER, name = "step", diff = `
 package game

 pair :: proc() -> (int, int) {
 	return 1, 2
 }

 run :: proc() {
 	_ = f(
 		pair(),
+		10,
 		3,
 	)
 	_ = f(
 		1,
 		2,
+		10,
 	)
 }

-f :: proc(a: int, b: int, rest: ..int) -> int {
+f :: proc(a: int, b: int, step: int, rest: ..int) -> int {
 	total := a
-	total += <sel|10|>
+	total += step
 	return total
 }
`, is_indexed = true)
}

@(test)
extract_parameter_renames_the_new_name_below_calls_through_a_group_of_another_file :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "step", diff = `
=== game/use.odin
 package game

 run :: proc() {
 	_ = other(
 		1,
+		10,
 	)
 	_ = other(
 		2,
+		10,
 	)
 }

-f :: proc(a: int) -> int {
+f :: proc(a: int, step: int) -> int {
 	total := a
-	total += <sel|10|>
+	total += step
 	return total
 }
=== game/names.odin
 package game

 g :: proc(s: string) -> int {
 	return 0
 }

 other :: proc{f, g}
`, is_indexed = true)
}

@(test)
extract_parameter_renames_the_new_name_below_calls_through_an_alias_of_another_file :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "step", diff = `
=== game/use.odin
 package game

 run :: proc() {
 	_ = other(
 		1,
+		10,
 	)
 	_ = other(
 		2,
+		10,
 	)
 }

-f :: proc(a: int) -> int {
+f :: proc(a: int, step: int) -> int {
 	total := a
-	total += <sel|10|>
+	total += step
 	return total
 }
=== game/names.odin
 package game

 other :: f
`, is_indexed = true)
}

@(test)
extract_parameter_renames_the_new_name_below_copies_of_a_default_on_several_lines :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "step", diff = `
 package game

 run :: proc() {
-	_ = f()
-	_ = f(a = 5)
+	_ = f((1 +
+	2) * 2)
+	_ = f(a = 5, step = 5 * 2)
 }

-f :: proc(a := 1 +
+f :: proc(step: int, a := 1 +
 	2) -> int {
 	total := a
-	total += <sel|a * 2|>
+	total += step
 	return total
 }
`, is_indexed = true)
}

@(test)
extract_parameter_renames_the_new_name_below_calls_that_it_leaves_alone :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "step", diff = `
 package game

 g :: proc(s: string) -> int {
 	return 0
 }

 either :: proc{f, g}

 run :: proc() {
 	_ = either(
 		"a",
 	)
 	_ = either(
 		1,
+		10,
 	)
 }

-f :: proc(a: int) -> int {
+f :: proc(a: int, step: int) -> int {
 	total := a
-	total += <sel|10|>
+	total += step
 	return total
 }
`, is_indexed = true)
	expect_refactoring(t, EXTRACT_PARAMETER + " with a default value", name = "step", diff = `
 package game

 run :: proc() {
 	_ = f(
 		1,
 	)
 }

-f :: proc(a: int) -> int {
+f :: proc(a: int, step: int = 10) -> int {
 	total := a
-	total += <sel|10|>
+	total += step
 	return total
 }
`, is_indexed = true)
}

@(test)
extract_parameter_renames_the_new_name_below_an_import_that_the_calls_keep_using :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_PARAMETER, name = "turn", diff = `
=== game/main.odin
 package game

 import "../angles"

 run :: proc() {
-	_ = f(1)
+	_ = f(1, angles.HALF)
 }

-f :: proc(n: int) -> int {
+f :: proc(n: int, turn: int) -> int {
 	total := n
-	total += <sel|angles.HALF|>
+	total += turn
 	return total
 }

=== angles/angles.odin
 package angles

 HALF :: 180
`, is_indexed = true)
}

@(test)
extract_parameter_refuses_beside_a_flag_with_no_name_after_it :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT_PARAMETER, "a syntax error", `
package game

f :: proc(#no_alias: ^int, n: int) -> int {
	return <sel|n * 2|>
}

run :: proc() {
	_ = f(nil, 1)
}
`, is_indexed = true)
}

@(test)
a_parameter_that_cannot_be_extracted_yet_runs_no_command :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code := "package game\n\ndamage :: proc(base: int) -> int {\n\treturn base * 2\n}\n"
	client := connect(t, code, testkit.default_options())
	defer testkit.disconnect(client)
	testkit.open_document(client, "main.odin", code)
	start := strings.index(code, "2")
	params := lsp.Code_Action_Params{text_document = {testkit.uri_in(client, "main.odin")}, range = {testkit.position_in(client, code, start), testkit.position_in(client, code, start + 1)}}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	for action in actions {
		if action.title != EXTRACT_PARAMETER {
			continue
		}
		testing.expectf(t, action.command == nil, "the action runs %v before its edit is known", action.command)
		answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "codeAction/resolve", action))
		testing.expectf(t, strings.contains(answer.error, "still being indexed"), "the action is answered with %q", answer.error if answer.error != "" else answer.result)
		return
	}
	testing.expectf(t, false, "%q is not offered: %v", EXTRACT_PARAMETER, actions)
}
