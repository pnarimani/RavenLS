package unit_tests

import "../testkit"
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

@(test)
refactorings_type_the_value_of_a_bit_field_and_of_a_union_ternary :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 Flags :: bit_field u8 { kind: u8 | 4 }

 run :: proc() -> Flags {
-	return Flags{kind = <sel|2|>}
+	value: u8 = 2
+	return Flags{kind = value}
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game

 Kind :: enum { A, B }
 Value :: union { int, Kind }

 run :: proc(n: Value, flag: bool) -> Value {
-	return <sel|n if flag else .B|>
+	value: Value = n if flag else .B
+	return value
 }
`)
}

@(test)
refactorings_leave_the_argument_whose_code_is_received :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "receives the code of its arguments", `
 package game

 check :: proc(value: int, code := #caller_expression(value)) {}

 run :: proc(n: int) {
 	check(<sel|n * 2|>)
 }
`)
}

@(test)
extract_variable_takes_code_out_of_an_assertion :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(n: int) {
-	assert(<sel|n * 2|> > 0)
+	product := n * 2
+	assert(product > 0)
 }
`)
}

@(test)
inline_variable_leaves_a_group_to_the_type_that_chooses_from_it :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "group of procedures", `
 package game

 narrow :: proc(x: f32) {}
 wide :: proc(x: int) {}
 take :: proc{narrow, wide}

 run :: proc() {
 	f<|>: proc(x: f32) = take
 	f(3)
 }
`)
}

@(test)
inline_variable_does_not_slice_a_constant :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "cannot be sliced", `
 package game

 run :: proc() {
 	li<|>st: []u8 = {1, 2, 3}
 	_ = list[1:]
 }
`)
}

@(test)
inline_variable_parenthesizes_braces_in_the_header_of_a_loop :: proc(t: ^testing.T) {
	expect_refactoring(t, "Inline constant", `
 package game

-LI<|>ST : [3]u8 : {1, 2, 3}
-
 run :: proc() {
-	for x in LIST {
+	for x in ([3]u8{1, 2, 3}) {
 		_ = x
 	}
 }
`, is_indexed = true)
}

@(test)
extract_variable_keeps_the_initial_value_of_a_static_constant :: proc(t: ^testing.T) {
	expect_refactoring(t, "Extract constant", `
 package game

 run :: proc() {
-	@(static) count := <sel|5|>
+	VALUE :: 5
+	@(static) count := VALUE
 	count += 1
 }
`)
}

@(test)
extract_variable_takes_a_bound_that_cannot_change_out_of_a_loop :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(s: []int) {
-	for i in 0 ..< <sel|len(s)|> {
+	count := len(s)
+	for i in 0 ..< count {
 		_ = i
 	}
 }
`)
	expect_refused_refactoring(t, EXTRACT, "is changed in between", `
 package game

 run :: proc() {
 	s := make([dynamic]int)
 	for i in 0 ..< <sel|len(s)|> {
 		append(&s, i)
 	}
 }
`)
}

@(test)
extract_all_leaves_a_returned_value_of_another_type :: proc(t: ^testing.T) {
	expect_refactoring(t, "Extract variable, replace 3 occurrences", `
 package game

 run :: proc(n: int) -> (u8, int) {
-	if n == <sel|0|> {
+	value := 0
+	if n == value {
-		return 0, 0
+		return 0, value
 	}
-	return 1, max(n, 0)
+	return 1, max(n, value)
 }
`)
}

@(test)
extract_variable_writes_bool_for_the_condition_of_a_ternary :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(n: int) -> int {
-	return 0 if <sel|n % 8 == 0|> else n
+	condition := n % 8 == 0
+	return 0 if condition else n
 }
`)
}

@(test)
extract_variable_writes_the_union_that_two_branches_are_variants_of :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 Number :: distinct i64
 Value :: union { Number, f64 }

 run :: proc(n: Number, x: f64) -> Value {
-	return <sel|n if n > 0 else x|>
+	number: Value = n if n > 0 else x
+	return number
 }
`)
}

@(test)
inline_variable_leaves_an_element_of_append_to_the_type_of_its_array :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game

 run :: proc(record: ^[dynamic]u8, names: ^[dynamic]string) {
-	quo<|>te: u8 = '"'
-	append(record, quote)
+	append(record, '"')
 }
`)
}

@(test)
inline_variable_parenthesizes_a_transmute_and_a_literal_in_a_header :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game

 run :: proc(a: u8, x: u16) {
-	wo<|>rd := transmute(u16)[2]u8{a, 1}
-	if word == x {}
+	if (transmute(u16)[2]u8{a, 1}) == x {}
 }
`)
	expect_refactoring(t, "Inline constant", `
 package game

 run :: proc() {
-	LI<|>ST :: [3]int{1, 2, 3}
-	for x in LIST {
+	for x in ([3]int{1, 2, 3}) {
 		_ = x
 	}
 }
`)
}

@(test)
extract_variable_keeps_the_argument_of_an_alias_of_an_intrinsic :: proc(t: ^testing.T) {
	expect_no_code_action(t, EXTRACT, `
 package game

 import "base:intrinsics"

 wide :: intrinsics.constant_utf16_cstring

 run :: proc() {
 	_ = wide(<sel|"NUL"|>)
 }
`)
}

@(test)
inline_constant_says_at_once_that_a_library_declares_it :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, "Inline constant", "declared in a library", `
 package game

 import "core:math"

 run :: proc() {
 	_ = math.P<|>I
 }
`, at_once = true)
}

@(test)
extract_variable_writes_the_whole_type_of_a_literal_beside_an_array :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(v: [3]f32) {
 	v := v
-	v += <sel|{1, 2, 3}|>
+	value: [3]f32 = {1, 2, 3}
+	v += value
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(v: [3]f32, k: f32) {
 	v := v
-	v += <sel|{1, 2, 3} * k|>
+	product: [3]f32 = {1, 2, 3} * k
+	v += product
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(v, n: [3]f32) {
 	v := v
-	v += <sel|auto_cast n|>
+	n2: [3]f32 = auto_cast n
+	v += n2
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(v: [3]f32) -> [3]f32 {
-	return v + <sel|{1, 2, 3}|>
+	value: [3]f32 = {1, 2, 3}
+	return v + value
 }
`)
}

@(test)
extract_variable_writes_the_type_of_a_literal_that_is_replaced_everywhere :: proc(t: ^testing.T) {
	expect_refactoring(t, "Extract variable, replace 2 occurrences", `
 package game

 run :: proc(v: [3]f32, k: f32) {
 	v := v
-	v += <sel|{1, 2, 3} * k|>
-	v -= {1, 2, 3} * k
+	product: [3]f32 = {1, 2, 3} * k
+	v += product
+	v -= product
 }
`)
}

@(test)
refactorings_know_the_library_behind_a_link :: proc(t: ^testing.T) {
	if testkit.symbolic_links_unavailable() {
		return
	}
	expect_refactoring(t, EXTRACT, `
=== sdk/base/runtime/core.odin
 package runtime
=== sdk/core/log/log.odin
 package log

 check :: proc(value: int, code := #caller_expression(value)) {}
=== linked -> sdk

=== ravenls.json
 {"odin_root": "linked"}
=== main.odin
 package game

 import "core:log"

 run :: proc(n: int) {
-	log.check(<sel|n * 2|>)
+	product := n * 2
+	log.check(product)
 }
`)
	expect_refused_refactoring(t, EXTRACT, "receives the code of its arguments", `
=== sdk/base/runtime/core.odin
package runtime
=== sdk/core/trace/trace.odin
package trace

check :: proc(value: int, code := #caller_expression(value)) {}
=== linked -> sdk
=== ravenls.json
{"odin_root": "linked"}
=== main.odin
package game

import "core:trace"

run :: proc(n: int) {
	trace.check(<sel|n * 2|>)
}
`)
}

@(test)
extract_variable_writes_the_array_type_of_a_literal_beside_a_number :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(v: [3]f32, k: f32) {
 	v := v
-	v += <sel|{1, 2, 3}|> * k
+	value: [3]f32 = {1, 2, 3}
+	v += value * k
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(v: [3]f32, k: f32) -> [3]f32 {
-	return v + <sel|{k, 0, 0}|> * k
+	value: [3]f32 = {k, 0, 0}
+	return v + value * k
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(v: [3]f32) {
 	v := v
-	v += <sel|{1, 2, 3} * 2|>
+	product: [3]f32 = {1, 2, 3} * 2
+	v += product
 }
`)
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(v: [3]f32) {
 	v := v
-	v += {1, 2, 3} * <sel|2|>
+	value: f32 = 2
+	v += {1, 2, 3} * value
 }
`)
}

@(test)
extract_variable_leaves_a_number_that_stands_for_another_type :: proc(t: ^testing.T) {
	expect_refactoring(t, "Extract variable, replace 4 occurrences", `
 package game

 run :: proc(x: $M/matrix[2, 2]$T) -> (y: M) {
-	d := x[0, <sel|1|>] * x[1, 0]
+	value := 1
+	d := x[0, value] * x[value, 0]
 	id := 1 / d
-	y[0, 0] = x[1, 1] * id
+	y[0, 0] = x[value, value] * id
 	return
 }
`)
	expect_refactoring(t, "Extract variable, replace 3 occurrences", `
 package game

 run :: proc(a: [3]f32) -> (rot: matrix[4, 4]f32) {
-	x := a[<sel|1|>] + a[1]
+	value := 1
+	x := a[value] + a[value]
 	rot = 1
-	rot[1, 0] = x
+	rot[value, 0] = x
 	return
 }
`)
}

@(test)
extract_variable_leaves_a_number_that_the_compiler_needs :: proc(t: ^testing.T) {
	expect_refactoring(t, "Extract variable, replace 2 occurrences", `
 package game

 import "base:intrinsics"

 fixed :: proc($n: int) {}

 run :: proc(count: ^int) {
-	count^ += <sel|1|>
+	value := 1
+	count^ += value
 	data := intrinsics.alloca(count^, 1)
 	fixed(1)
-	count^ -= 1
+	count^ -= value
 	_ = data
 }
`)
}

@(test)
extract_variable_keeps_a_string_that_has_to_be_a_constant :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 show :: proc(value: any) {}

 run :: proc() {
-	show(cstring(<sel|"abc"|>))
+	text: cstring = "abc"
+	show(cstring(text))
 }
`)
}

@(test)
inline_variable_writes_the_type_that_type_of_asks_for :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game

 run :: proc() {
-	co<|>unt := 3
-	y: type_of(count) = 4
+	y: type_of(int(3)) = 4
 	_ = y
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 run :: proc() {
-	co<|>unt := 3
-	y: type_of(count + 1) = 4
+	y: type_of(int(3) + 1) = 4
 	_ = y
 }
`)
}

@(test)
refactorings_know_a_package_of_a_project_from_one_of_the_library :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "receives the code of its arguments", `
=== core/log/log.odin
package log

check :: proc(value: int, code := #caller_expression(value)) {}

=== main.odin
package game

import "core/log"

run :: proc(n: int) {
	log.check(<sel|n * 2|>)
}
`)
}
