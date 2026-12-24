package unit_tests

import "core:testing"

@(private = "file")
REPLACE_2 :: "Extract variable, replace 2 occurrences"

@(test)
refactorings_see_writes_to_a_variable_whose_address_is_taken :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 run :: proc() {
 	x := 1
 	p := &x
 	o<|>ld := x
 	p^ = 2
 	_ = old
 }
`)
}

@(test)
refactorings_see_that_a_loop_value_taken_by_reference_is_memory_of_the_collection :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 run :: proc(xs: []int) {
 	for &v in xs {
 		o<|>ld := v
 		xs[0] = 2
 		_ = old
 	}
 }
`)
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 run :: proc(xs: []int) {
 	for &v in xs {
 		o<|>ld := xs[0]
 		v = 2
 		_ = old
 	}
 }
`)
}

@(test)
refactorings_see_changes_before_a_deferred_statement_runs :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "changed in between", `
 package game

 use :: proc(value: int) {}

 run :: proc() {
 	x := 1
 	o<|>ld := x
 	defer use(old)
 	x = 2
 }
`)
}

@(test)
refactorings_see_changes_later_in_a_loop :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "changed in between", `
 package game

 use :: proc(value: int) {}

 run :: proc() {
 	x := 1
 	o<|>ld := x
 	for i := 0; i < 2; i += 1 {
 		use(old)
 		x += 1
 	}
 }
`)
}

@(test)
refactorings_see_that_measuring_a_cstring_reads_memory :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 run :: proc(name: cstring, buffer: []u8) {
 	c<|>ount := len(name)
 	buffer[0] = 0
 	_ = count
 }
`)
}

@(test)
refactorings_do_not_drop_a_division_that_can_fail :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "can fail", `
 package game

 run :: proc(a, b: int) {
 	q<|>uotient := a / b
 }
`)
}

@(test)
refactorings_see_that_a_thread_local_variable_keeps_what_calls_write :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 run :: proc(depth: int) {
 	@(thread_local) calls: int
 	o<|>ld := calls
 	calls = 0
 	if depth > 0 {
 		run(depth - 1)
 	}
 	_ = old
 }
`)
}

@(test)
refactorings_see_writes_through_a_slice_that_shares_the_memory :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 run :: proc(xs: []int) {
 	ys := xs
 	o<|>ld := xs[0]
 	ys[0] = 2
 	_ = old
 }
`)
}

@(test)
extract_variable_does_not_move_the_right_side_of_or_else :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "only", `
 package game

 next :: proc() -> int { return 1 }

 run :: proc(m: Maybe(int)) {
 	_ = m.? or_else <sel|next()|>
 }
`)
}

@(test)
extract_variable_does_not_move_out_of_a_post_statement :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "every time", `
 package game

 run :: proc(k: int) {
 	for i := 0; i < 10; i += <sel|k * 2|> {
 		_ = i
 	}
 }
`)
}

@(test)
extract_variable_is_refused_behind_a_comment_after_do :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "comment behind", `
 package game

 use :: proc(value: int) {}

 run :: proc(x: bool, y: int) {
 	if x do /* why */ use(<sel|y + 1|>)
 }
`)
}

@(test)
inline_constant_is_refused_when_each_target_declares_it :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE_CONSTANT, "several declarations", `
=== main.odin
package game

use :: proc(value: int) {}

run :: proc() {
	use(LI<|>MIT)
}
=== limit_windows.odin
#+build windows
package game

LIMIT :: 1
=== limit_other.odin
#+build linux, darwin
package game

LIMIT :: 2
`, is_indexed = true)
}

@(test)
inline_constant_is_refused_when_an_excluded_folder_uses_it :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE_CONSTANT, "would not be changed", `
=== odinls.json
{"exclude": ["build"]}
=== shapes/shapes.odin
package shapes

SI<|>DES :: 4
=== build/report/report.odin
package report

import "../../shapes"

report :: proc() { _ = shapes.SIDES }
`, is_indexed = true)
}

@(test)
inline_constant_is_refused_when_a_usage_cannot_be_told :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE_CONSTANT, "nobody can tell", `
=== main.odin
package game

LI<|>MIT :: 4

run :: proc() {
	_ = missing.LIMIT
}
`, is_indexed = true)
}

@(test)
replace_all_is_not_offered_to_compute_earlier_what_can_fail :: proc(t: ^testing.T) {
	expect_no_code_action(t, REPLACE_2, `
 package game

 use :: proc(value: int) {}

 run :: proc(a, b: int) {
 	if b != 0 {
 		use(<|>a / b)
 	}
 	if b != 0 {
 		use(a / b)
 	}
 }
`)
}

@(test)
replace_all_does_not_take_other_variables_of_the_same_name :: proc(t: ^testing.T) {
	expect_no_code_action(t, REPLACE_2, `
 package game

 use :: proc(value: int) {}

 run :: proc(x: int) {
 	use(<|>x + 1)
 	{
 		x := 2
 		use(x + 1)
 	}
 }
`)
}

@(test)
extract_variable_leaves_what_a_loop_works_on_in_place :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "in place", `
 package game

 Board :: struct { cells: [4]int }

 run :: proc(b: ^Board) {
 	for &cell in <sel|b.cells|> {
 		cell += 1
 	}
 }
`)
}

@(test)
inline_constant_is_refused_when_a_when_of_the_package_declares_it_again :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE_CONSTANT, "several declarations", `
=== main.odin
package game

when ODIN_OS == .Windows {
	LIMIT :: 1
} else {
	LIMIT :: 2
}

use :: proc(value: int) {}

run :: proc() {
	use(LI<|>MIT)
}
`, is_indexed = true)
}

@(test)
replace_all_leaves_the_places_that_need_a_constant :: proc(t: ^testing.T) {
	expect_refactoring(t, REPLACE_2, `
 package game

 use :: proc(value: int) {}

 run :: proc(n: int) {
-	use(<|>4)
-	buffer: [4]int
-	switch n {
-	case 4:
-		use(4)
-	}
-	_ = buffer
+	value := 4
+	use(value)
+	buffer: [4]int
+	switch n {
+	case 4:
+		use(value)
+	}
+	_ = buffer
 }
`)
}
