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
delete_parameter_is_disabled_when_a_value_passed_to_itself_has_to_stay :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "'acc' is still used", `
 package game

 count: int

 g :: proc(x: int) -> int {
 	count += 1
 	return x
 }

 f :: proc(n, <|>acc: int) {
 	if n > 0 do f(n - 1, g(acc))
 }
`, is_indexed = true, at_once = true)
}

@(test)
delete_parameter_drops_computed_values_passed_to_itself :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(n, <|>acc: int) {
-	if n > 0 do f(n - 1, min(acc, 10) + 1)
+f :: proc(n: int) {
+	if n > 0 do f(n - 1)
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
delete_parameter_keeps_the_locals_of_every_procedure_in_a_when :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

 when true {
 	first :: proc() {
 		x := 1
-		f(x)
+		_ = x
+		f()
 	}

 	second :: proc() {
 		y := 2
-		f(y)
+		_ = y
+		f()
 	}
 }

-f :: proc(<|>n: int) {}
+f :: proc() {}
`, is_indexed = true)
}

@(test)
delete_parameter_drops_the_locals_that_a_removed_argument_declares :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(a: int, <|>then: proc()) {}
+f :: proc(a: int) {}

 run :: proc() {
-	f(1, proc() {
-		y := 2
-		for x in 0 ..< y {
-			_ = x
-		}
-	})
+	f(1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_keeps_the_only_argument_of_a_call :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(<|>a: int) -> int { return 0 }
+f :: proc() -> int { return 0 }

 next :: proc() -> int { return 1 }
 g :: proc(n: int) -> int { return n }

 run :: proc() {
-	_ = f(next())
+	_ = next()
+	_ = f()
-	_ = f(g(f(2)))
+	_ = g(f())
+	_ = f()
-	_ = f((next()))
+	_ = (next())
+	_ = f()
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

@(test)
delete_parameter_changes_every_variant_for_the_targets :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
=== game/io_linux.odin
 package game

-open :: proc(<|>path: string, flags: int) -> int {
+open :: proc(flags: int) -> int {
 	return flags
 }
=== game/io_windows.odin
 package game

-open :: proc(path: string, flags: int) -> int {
+open :: proc(flags: int) -> int {
 	return flags
 }
=== game/io_darwin.odin
 package game

-open :: proc(path: string, flags: int) -> int {
+open :: proc(flags: int) -> int {
 	return flags
 }
=== game/use.odin
 package game

 run :: proc() {
-	_ = open("a", 1)
+	_ = open(1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_changes_every_branch_of_a_when :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

 when ODIN_OS == .Windows {
-	f :: proc(a: int, b: int) {}
+	f :: proc(a: int) {}
 } else {
-	f :: proc(a: int, <|>b: int) {}
+	f :: proc(a: int) {}
 }

 run :: proc() {
-	f(1, 2)
+	f(1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_deals_with_flags_comments_and_several_names :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

 Box :: struct { x: int }

-f :: proc(#by_ptr <|>box: Box, /* count */ n: int, using other: ^Box = nil) {}
+f :: proc(/* count */ n: int, using other: ^Box = nil) {}

 run :: proc() {
-	f(Box{}, 2)
+	f(2)
 }
`, is_indexed = true)
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(a, b, <|>c: int) {}
+f :: proc(a, b: int) {}

 run :: proc() {
-	f(1, 2, 3)
-	f(c = 3, b = 2, a = 1)
+	f(1, 2)
+	f(b = 2, a = 1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_refuses_values_that_come_from_one_call :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "one of the values of 'pair()'", `
 package game

 f :: proc(<|>a: int, b: int) {}

 pair :: proc() -> (int, int) {
 	return 1, 2
 }

 run :: proc() {
 	f(pair())
 }
`, is_indexed = true)
}

@(test)
delete_parameter_refuses_values_of_one_call_behind_other_values_of_a_variadic_one :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "one of the values of 'pair()' is the argument of 'rest'", `
 package game

 f :: proc(a: int, <|>rest: ..int) {}

 pair :: proc() -> (int, int) {
 	return 1, 2
 }

 run :: proc() {
 	f(0, 1, pair())
 }
`, is_indexed = true)
}

@(test)
delete_parameter_refuses_names_that_others_need :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "'x' declares 'T', which is used", `
 package game

 f :: proc(<|>x: $T) -> (result: T) {
 	return
 }
`, is_indexed = true)
	expect_refused_refactoring(t, DELETE_PARAMETER, "'using p' brings", `
 package game

 Box :: struct { size: int }

 f :: proc(using <|>p: ^Box) -> int {
 	return size
 }
`, is_indexed = true)
	expect_refused_refactoring(t, DELETE_PARAMETER, "syntax error", `
=== game/a.odin
 package game

 f :: proc(<|>a: int) {}
=== game/b.odin
 package game

 g :: proc() {
 	f(1)
 	x := 
 }
`, is_indexed = true)
}

@(test)
delete_parameter_keeps_windows_line_endings :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, "\n package game\r\n \r\n f :: proc(\r\n \ta: int,\r\n-\t<|>b: int,\r\n ) -> int {\r\n \treturn a\r\n }\r\n \r\n run :: proc() {\r\n-\t_ = f(1, 2)\r\n+\t_ = f(1)\r\n }\r\n", is_indexed = true)
}

@(test)
delete_parameter_refuses_members_of_a_group_that_would_take_the_same_arguments :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "two members of a procedure group", `
 package game

 one :: proc(a: int, <|>b: f32) {}

 two :: proc(a: int) {}

 pick :: proc{one, two}
`, is_indexed = true)
}

@(test)
delete_parameter_works_through_using_of_a_package_and_with_caller_location :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
=== game/log.odin
 package game

-log :: proc(<|>level: int, loc := #caller_location) {}
+log :: proc(loc := #caller_location) {}
=== main.odin
 #+feature using-stmt
 package main

 import "game"

 main :: proc() {
 	using game
-	log(1)
-	game.log(2, loc = {})
+	log()
+	game.log(loc = {})
 }
`, is_indexed = true)
}

@(test)
delete_parameter_refuses_calls_in_folders_that_the_project_excludes :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "a folder that the project excludes", `
=== ravenls.json
 {"exclude": ["old"]}
=== game/a.odin
 package game

 f :: proc(<|>a: int) {}
=== old/b.odin
 package old

 import "../game"

 g :: proc() {
 	game.f(1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_removes_one_that_alone_determines_a_generic_type :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(<|>x: $T, n: int) -> int {
+f :: proc(n: int) -> int {
 	return n
 }

 run :: proc() {
-	_ = f(1.5, 2)
+	_ = f(2)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_refuses_when_a_group_would_choose_another_member :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "a call would not mean the same", `
 package game

 one :: proc(a: f32, <|>b: int) {}

 two :: proc(a: int) {}

 pick :: proc{one, two}

 run :: proc() {
 	pick(1, 2)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_refuses_procedures_that_something_else_calls :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "has the attribute 'init'", `
 package game

 @(init)
 f :: proc "contextless" (<|>a: int) {}
`, is_indexed = true)
	expect_refused_refactoring(t, DELETE_PARAMETER, "an attribute in main.odin:5 names 'f'", `
 package game

 f :: proc(<|>a: int) {}

 @(deferred_in = f)
 g :: proc(a: int) {}
`, is_indexed = true)
	expect_refused_refactoring(t, DELETE_PARAMETER, "used as a value", `
 package game

 f :: proc(<|>a: int) {}

 Table :: struct {
 	run: proc(a: int),
 }

 table := Table{f}
`, is_indexed = true)
}

@(test)
delete_parameter_waits_for_the_index :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "still being indexed", `
 package game

 f :: proc(<|>a: int) {}
`)
}

@(test)
delete_parameter_refuses_calls_it_cannot_change :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "a syntax error in game/b.odin", `
=== game/a.odin
 package game

 f :: proc(<|>a: int) {}
=== game/b.odin
 package game

 g :: proc() {
 	f(1
 }
`, is_indexed = true)
	expect_refused_refactoring(t, DELETE_PARAMETER, "used as a value", `
 package game

 Box :: struct {
 	grow: proc(box: ^Box, by: int),
 }

 grow :: proc(box: ^Box, <|>by: int) {}

 run :: proc(box: ^Box) {
 	box.grow = grow
 	box->grow(1)
 }
`, is_indexed = true)
	expect_refused_refactoring(t, DELETE_PARAMETER, "foreign", `
 package game

 foreign import lib "system:c"

 foreign lib {
 	f :: proc(<|>a: i32) ---
 }
`, is_indexed = true)
}

@(test)
delete_parameter_refuses_a_variant_that_is_another_name_for_a_procedure :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "another variant of 'f' is not written out as a procedure, in game/a_linux.odin:5", `
=== game/a_windows.odin
 package game

 f :: proc(<|>a: int) {}
=== game/a_linux.odin
 package game

 g :: proc(a: int) {}

 f :: g
`, is_indexed = true)
}

@(test)
delete_parameter_keeps_a_typeid_beside_it_whole :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(id: typeid, <|>flush := true) {
+f :: proc(id: typeid) {
 	_ = id
 }
`, is_indexed = true)
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(<|>id: typeid, n: int) -> int {
+f :: proc(n: int) -> int {
 	return n
 }

 run :: proc() {
-	_ = f(int, 1)
+	_ = f(1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_does_not_move_a_call_that_runs_something_later :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, DELETE_PARAMETER, "'hold()' has effects and runs something at the end of the block around it", `
 package game

 release :: proc() {}

 @(deferred_none=release)
 hold :: proc() -> int { return 1 }

 open :: proc(<|>flags: int) {}

 run :: proc() {
 	if open(hold()); true {
 	}
 }
`, is_indexed = true)
}

@(test)
delete_parameter_deals_with_a_call_of_itself_in_a_removed_argument :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(a: int, <|>b: int) -> int { return a }
+f :: proc(a: int) -> int { return a }

 g :: proc() -> int { return 1 }

 run :: proc() {
-	_ = f(1, f(2, 3))
-	_ = f(1, f(2, g()))
-	_ = f(1, f(2, f(3, g())))
+	_ = f(2)
+	_ = f(1)
+	_ = g()
+	_ = f(2)
+	_ = f(1)
+	_ = g()
+	_ = f(3)
+	_ = f(2)
+	_ = f(1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_drops_a_call_of_itself_in_a_removed_procedure_literal :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(a: int, <|>then: proc()) {}
+f :: proc(a: int) {}

 run :: proc() {
-	f(1, proc() { f(2, nil) })
+	f(1)
 }
`, is_indexed = true)
}

@(test)
delete_parameter_leaves_no_statement_for_a_call_that_is_never_evaluated :: proc(t: ^testing.T) {
	expect_refactoring(t, DELETE_PARAMETER, `
 package game

-f :: proc(a: int, <|>b: int) -> int { return a }
+f :: proc(a: int) -> int { return a }

 g :: proc() -> int { return 1 }

 run :: proc() {
-	x: type_of(f(1, g())) = 1
-	_ = size_of(f(x, g()))
+	x: type_of(f(1)) = 1
+	_ = size_of(f(x))
 }
`, is_indexed = true)
}

@(test)
delete_parameter_refuses_to_change_a_call_that_is_received_as_text :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, "Delete parameter", "'check' receives the code", `
package game

check :: proc(value: int, code := #caller_expression(value)) {}

f :: proc(n: int, <|>unused: int) -> int {
	return n
}

run :: proc() {
	check(f(1, 2))
}
`, is_indexed = true)
}

@(test)
delete_parameter_counts_a_value_given_to_a_local_of_the_same_name_as_used :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, "Delete parameter", "'depth' is still used", `
package game

visit :: proc(<|>depth: int, n: int) {
	if n > 0 {
		visit := proc(a, b: int) {}
		visit(depth, n - 1)
	}
}

run :: proc() {
	visit(0, 2)
}
`, is_indexed = true)
}

@(test)
delete_parameter_counts_a_value_given_to_another_package_as_used :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, "Delete parameter", "'depth' is still used", `
=== game/walk.odin
package game

import "../trees"

visit :: proc(<|>depth: int, n: int) {
	trees.visit(depth, n)
}

=== trees/trees.odin
package trees

visit :: proc(a, b: int) {}
`, is_indexed = true)
}

@(test)
delete_parameter_survives_a_flag_with_no_name_after_it :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, "Delete parameter", "cannot be read", `
package game

f :: proc(#no_alias<|>: ^int, n: int) {}
`, is_indexed = true)
}

@(test)
delete_parameter_keeps_an_import_that_nobody_used_before :: proc(t: ^testing.T) {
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
=== other/other.odin
 package other

 X :: 1
=== main.odin
 package main

 import "game"
 import "other"
-import "shared"

 main :: proc() {
-	_ = game.damage(1,
-		shared.LIMIT)
+	_ = game.damage(1)
 }
`, is_indexed = true)
}
