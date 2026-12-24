package unit_tests

import "core:strings"
import "core:testing"

INLINE :: "Inline variable"
INLINE_CONSTANT :: "Inline constant"

@(test)
inline_variable_replaces_every_usage_and_removes_the_declaration :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 draw :: proc(size: int) {}
 
 run :: proc(width, height: int) {
-	area := width * height
-	draw(area)
-	draw(ar<|>ea * 2)
+	draw(width * height)
+	draw(width * height * 2)
 }
`)
}

@(test)
inline_variable_adds_parentheses_only_where_precedence_needs_them :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 Point :: struct { x: int }
 
 run :: proc(a, b: int, p: ^Point) {
-	s<|>um := a + b
-	_ = sum * 2
-	_ = 2 * sum
-	_ = sum + 1
-	_ = 1 + sum
-	_ = -sum
-	_ = sum == 3 && sum > 1
-	_ = []int{sum}
+	_ = (a + b) * 2
+	_ = 2 * (a + b)
+	_ = a + b + 1
+	_ = 1 + (a + b)
+	_ = -(a + b)
+	_ = a + b == 3 && a + b > 1
+	_ = []int{a + b}
 }
`)
	expect_refactoring(t, INLINE, `
 package game
 
 Point :: struct { x: int }
 
 run :: proc() {
-	o<|>rigin := Point{1}
-	if origin.x > 0 {}
-	if origin == {} {}
+	if (Point{1}).x > 0 {}
+	if (Point{1}) == {} {}
 }
`)
	expect_refactoring(t, INLINE, `
 package game
 
 run :: proc(a: int) {
-	n<|>egated := -a
-	_ = -negated
-	_ = a - negated
+	_ = -(-a)
+	_ = a - -a
 }
`)
}

@(test)
inline_variable_keeps_the_type_of_the_declaration :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 set :: proc(level: u8) {}
 wide :: proc(level: int) {}
 
 run :: proc() {
-	level<|>: u8 = 1
-	set(level)
-	copied := level
-	widened := int(level)
+	set(1)
+	copied := u8(1)
+	widened := int(u8(1))
 }
`)
	expect_refactoring(t, INLINE, `
 package game
 
 Color :: enum { Red, Green }
 
 paint :: proc(color: Color) {}
 
 run :: proc() {
-	gr<|>een: Color = .Green
-	paint(green)
-	other := green
+	paint(.Green)
+	other := Color.Green
 }
`)
	expect_refactoring(t, INLINE, `
 package game
 
 Point :: struct { x, y: int }
 
 move :: proc(to: Point) {}
 
 run :: proc() {
-	po<|>int: Point = {1, 2}
-	move(point)
-	other := point
+	move({1, 2})
+	other := Point{1, 2}
 }
`)
	expect_refactoring(t, INLINE, `
 package game
 
 Value :: union { int, f32 }
 
 use :: proc(value: any) {}
 
 run :: proc(count: int) {
-	va<|>lue: Value = count
-	use(value)
+	use(Value(count))
 }
`)
}

@(test)
inline_variable_undoes_extract_variable :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 set :: proc(level: u8) {}
 
 run :: proc() {
-	va<|>lue: u8 = 3
-	set(value)
+	set(3)
 }
`)
}

@(test)
inline_variable_works_on_the_statement_of_an_if :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 run :: proc(items: []int) {
-	if co<|>unt := len(items); count > 4 {}
+	if len(items) > 4 {}
 }
`)
}

@(test)
inline_variable_removes_one_of_several_names :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 run :: proc() -> int {
-	fir<|>st, second := 1, 2
-	return first + second
+	second := 2
+	return 1 + second
 }
`)
}

@(test)
inline_variable_moves_a_call_to_the_only_usage_right_after :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 next :: proc() -> int { return 1 }
 use :: proc(value: int) {}
 
 run :: proc() {
-	val<|>ue := next()
-	other := 2
-	use(value)
+	other := 2
+	use(next())
 }
`)
}

@(test)
inline_variable_refuses_to_change_how_often_something_happens :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "'next' would be called 2 times", `
package game

next :: proc() -> int { return 1 }

run :: proc() -> int {
	val<|>ue := next()
	return value + value
}
`)
	expect_refused_refactoring(t, INLINE, "never used", `
package game

next :: proc() -> int { return 1 }

run :: proc() {
	val<|>ue := next()
}
`)
	expect_refused_refactoring(t, INLINE, "only sometimes or more than once", `
package game

next :: proc() -> int { return 1 }

run :: proc(want: bool) {
	val<|>ue := next()
	if want {
		_ = value
	}
}
`)
	expect_refused_refactoring(t, INLINE, "code in between", `
package game

next :: proc() -> int { return 1 }
log :: proc() {}

run :: proc() {
	val<|>ue := next()
	log()
	_ = value
}
`)
}

@(test)
inline_variable_refuses_when_what_it_reads_changes :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "'a' is changed in between", `
package game

run :: proc() {
	a := 1
	cop<|>y := a
	a = 2
	_ = copy
}
`)
	expect_refused_refactoring(t, INLINE, "'a' is changed in between", `
package game

run :: proc() {
	a := 1
	cop<|>y := a
	for i in 0 ..< 3 {
		_ = copy
		a += i
	}
}
`)
	expect_refused_refactoring(t, INLINE, "may change what is read", `
package game

counter: int

bump :: proc() { counter += 1 }

run :: proc() {
	be<|>fore := counter
	bump()
	_ = before
}
`)
}

@(test)
inline_variable_refuses_a_variable_that_is_written_or_addressed :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "assigned again", `
package game

run :: proc() {
	to<|>tal := 0
	total += 1
}
`)
	expect_refused_refactoring(t, INLINE, "address is taken", `
package game

set :: proc(value: ^int) {}

run :: proc() {
	to<|>tal := 0
	set(&total)
}
`)
}

@(test)
inline_variable_refuses_a_name_that_means_something_else_at_the_usage :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "'width' means something else", `
package game

run :: proc(width: int) {
	dou<|>bled := width * 2
	{
		width := 3
		_ = doubled + width
	}
}
`)
}

@(test)
inline_variable_refuses_what_has_no_single_value :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "no value", `
package game

run :: proc() {
	to<|>tal: int
}
`)
	expect_refused_refactoring(t, INLINE, "several values", `
package game

pair :: proc() -> (int, int) { return 1, 2 }

run :: proc() {
	fir<|>st, second := pair()
}
`)
	expect_refused_refactoring(t, INLINE, "package, which other code can change", `
package game

limit := 3

run :: proc() {
	_ = lim<|>it
}
`)
	expect_no_code_action(t, INLINE, `
package game

run :: proc(limit: int) {
	_ = lim<|>it
}
`)
}

@(test)
inline_variable_refuses_what_the_compiler_would_reject :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "division by zero", `
package game

run :: proc(a: int) {
	ze<|>ro := 0
	_ = a / zero
}
`)
	expect_refused_refactoring(t, INLINE, "out of range", `
package game

run :: proc(items: [3]int) {
	at<|> := 5
	_ = items[at]
}
`)
	expect_refused_refactoring(t, INLINE, "as a constant", `
package game

run :: proc() {
	lar<|>ge := 300
	_ = u8(large)
}
`)
	expect_refused_refactoring(t, INLINE, "as a constant", `
package game

run :: proc() {
	val<|>ue: u8 = 200
	_ = value + 100
}
`)
}

@(test)
inline_constant_in_a_procedure :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE_CONSTANT, `
 package game
 
 run :: proc() {
-	SI<|>ZE :: 2 + 2
-	buffer: [SIZE * 2]u8
+	buffer: [(2 + 2) * 2]u8
 }
`)
}

@(test)
inline_constant_of_a_package_in_every_file :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE_CONSTANT, `
=== main.odin
 package game
 
-// How many there are.
-CO<|>UNT :: 2 + 2
-
 run :: proc() {
-	_ = COUNT * 2
+	_ = (2 + 2) * 2
 }
=== other.odin
 package game
 
 also :: proc() -> int {
-	return COUNT
+	return 2 + 2
 }
`, is_indexed = true)
}

@(test)
inline_constant_keeps_a_written_type_and_the_names_of_its_package :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE_CONSTANT, `
=== main.odin
 package game
 
 import "shapes"
 
 run :: proc() {
-	_ = shapes.SI<|>DES
+	_ = u8(shapes.BASE + 1)
 }
=== shapes/shapes.odin
 package shapes
 
 BASE :: 3
-SIDES: u8 : BASE + 1
`, is_indexed = true)
}

@(test)
inline_variable_keeps_crlf_and_the_rest_of_the_line :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, "\n package game\r\n \r\n run :: proc(a: int) {\r\n-\tdou<|>bled := a * 2 // twice\r\n-\t/* größe */ _ = doubled\r\n+\t// twice\r\n+\t/* größe */ _ = a * 2\r\n }\r\n")
}

@(test)
inline_variable_keeps_an_address_that_does_not_change :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 Point :: struct { x: int }
 
 move :: proc(point: ^Point) {}
 
 run :: proc() {
 	point: Point
-	ref<|>erence := &point
-	move(reference)
-	point.x = 2
-	move(reference)
+	move(&point)
+	point.x = 2
+	move(&point)
 }
`)
	expect_refused_refactoring(t, INLINE, "created 2 times", `
package game

Point :: struct { x: int }

move :: proc(point: ^Point) {}

run :: proc() {
	ref<|>erence := &Point{}
	move(reference)
	move(reference)
}
`)
}

@(test)
inline_variable_wraps_what_must_not_stand_in_a_binary_expression :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 run :: proc(value: Maybe(int)) -> (result: int, ok: bool) {
-	fou<|>nd := value.? or_return
-	return found * 2, true
+	return (value.? or_return) * 2, true
 }
`)
	expect_refactoring(t, INLINE, `
 package game
 
 run :: proc(a, b: int) -> bool {
-	lar<|>ger := a > b
-	smaller := !larger
-	return smaller
+	smaller := !(a > b)
+	return smaller
 }
`)
}

@(test)
inline_variable_knows_that_offset_of_names_a_field :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 Entry :: struct { len: int, str: [1]u8 }
 
 run :: proc() -> int {
-	of<|>fset := offset_of(Entry, str)
-	return int(offset)
+	return int(offset_of(Entry, str))
 }
`)
}

@(test)
inline_variable_into_named_arguments_generics_and_defer :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 log :: proc(value: $T) {}
 
 run :: proc(items: []int) {
-	fir<|>st := len(items)
-	defer log(value = first)
-	log(first)
+	defer log(value = len(items))
+	log(len(items))
 }
`)
}

@(test)
inline_variable_reaches_into_a_loop_that_changes_nothing :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 run :: proc(items: []int) -> int {
 	total := 0
-	la<|>st := len(items) - 1
-	for i in 0 ..< last {
+	for i in 0 ..< len(items) - 1 {
 		total += i
 	}
 	return total
 }
`)
}

@(test)
inline_constant_is_refused_until_the_index_is_ready :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE_CONSTANT, "being indexed", `
package game

SI<|>ZE :: 4

run :: proc() -> int {
	return SIZE
}
`)
}

@(test)
inline_constant_reaches_the_files_of_other_targets :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE_CONSTANT, `
=== main.odin
 package game
 
-SI<|>ZE :: 4
-
 first :: proc() -> int {
-	return SIZE
+	return 4
 }
=== start_windows.odin
 package game
 
 second :: proc() -> int {
-	return SIZE
+	return 4
 }
`, is_indexed = true)
}

@(test)
inline_variable_skips_a_byte_order_mark_and_keeps_line_ends :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, "\n \ufeffpackage game\r\n \r\n run :: proc(a: int) -> int {\r\n-\tpro<|>duct := a * 2\r\n-\treturn product + 1\r\n+\treturn a * 2 + 1\r\n }\r\n")
}

@(test)
inline_variable_is_refused_when_a_defer_would_see_a_later_value :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "'x' is changed in between", `
package game

run :: proc() {
	x := 1
	ne<|>xt := x + 1
	defer log(next)
	x = 10
}

log :: proc(value: int) {}
`)
}

@(test)
inline_variable_writes_no_type_where_the_place_asks_for_the_default :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game
 
 run :: proc(area: [4]f32) -> bool {
-	se<|>cond := 1
-	return area[0] < area[2] && area[second] < area[3]
+	return area[0] < area[2] && area[1] < area[3]
 }
`)
}

@(test)
inline_variable_sees_what_the_branches_of_other_targets_do :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "it is assigned again", `
package game

run :: proc() {
	sp<|>eed := 1
	when ODIN_OS == .Windows {
		speed = 2
	}
	log(speed)
}

log :: proc(value: int) {}
`)
	expect_refused_refactoring(t, INLINE, "'base' is changed in between", `
package game

run :: proc() {
	base := 1
	sp<|>eed := base + 1
	when ODIN_OS == .Windows {
		base = 2
	}
	log(speed)
}

log :: proc(value: int) {}
`)
	expect_refused_refactoring(t, INLINE, "is called in between", `
package game

count := 0

run :: proc() {
	se<|>en := count
	when ODIN_OS == .Windows {
		reset()
	}
	log(seen)
}

reset :: proc() { count = 0 }
log :: proc(value: int) {}
`)
}

@(test)
inline_variable_takes_nothing_as_safe_in_files_of_other_targets :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "'base' is changed in between", `
=== game/start_windows.odin
package game

run :: proc() {
	base := 1
	sp<|>eed := base + 1
	base = 2
	log(speed)
}

log :: proc(value: int) {}
`)
	expect_refused_refactoring(t, INLINE, "is called in between", `
=== game/start_windows.odin
package game

count := 0

run :: proc() {
	se<|>en := count
	reset()
	log(seen)
}

reset :: proc() { count = 0 }
log :: proc(value: int) {}
`)
	expect_refused_refactoring(t, INLINE, "", `
#+build ignore
package game

run :: proc() {
	base := 1
	sp<|>eed := base + 1
	base = 2
	log(speed)
}

log :: proc(value: int) {}
`)
}

@(test)
inline_variable_leaves_calls_that_run_something_later :: proc(t: ^testing.T) {
	for callee in ([]string{"lock", "alias", "either"}) {
		expect_refused_refactoring(t, INLINE, "at the end of the block", strings.concatenate({`
package game

@(deferred_none = unlock)
lock :: proc() -> bool { return true }
other :: proc(count: int) -> bool { return true }
unlock :: proc() {}
alias :: lock
either :: proc{lock, other}

run :: proc() {
	ta<|>ken := `, callee, `()
	if taken {
		log()
	}
}

log :: proc() {}
`}, context.temp_allocator))
	}
}

@(test)
inline_variable_is_refused_when_a_name_of_its_value_is_unknown :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "'missing' in its value is unknown", `
package game

run :: proc() {
	sp<|>eed := missing + 1
	log(speed)
}

log :: proc(value: int) {}
`)
}

@(test)
inline_variable_is_refused_when_the_copied_type_is_unknown :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "is unknown, so the change cannot be checked", `
package game

run :: proc() {
	sp<|>eed: Missing = 1
	log(speed)
}

log :: proc(value: int) {}
`)
}

@(test)
inline_constant_reaches_usages_in_branches_of_other_targets :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE_CONSTANT, `
=== main.odin
 package game
 
-LI<|>MIT :: 4
-
 run :: proc() {
 	when ODIN_OS == .Windows {
-		log(LIMIT)
+		log(4)
 	}
-	log(LIMIT)
+	log(4)
 }
 
 log :: proc(value: int) {}
`, is_indexed = true)
}
