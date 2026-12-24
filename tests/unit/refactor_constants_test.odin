package unit_tests

import "core:testing"

@(private = "file")
FOLDED :: "as a constant"

@(test)
inline_variable_refuses_to_let_the_compiler_compute_what_ran_before :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc() {
 	x<|> := 5
 	_ = x / 2.0
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc() {
 	x<|> := 1
 	_ = x + 'a'
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc() {
 	x<|>: u8 = 1
 	_ = -x
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc() {
 	x<|>: u8 = 200
 	_ = x + 50 + 50
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc() {
 	x<|> := 1
 	_ = x << 63
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc() {
 	ratio<|> := 2.7
 	_ = int(ratio)
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc() {
 	b<|>: u8 = 100
 	_ = u8(200) + b
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc() {
 	n<|>: u16 = 100
 	_ = (n * n * n) % 1000
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc() {
 	x<|> := size_of(int)
 	_ = x / 3.0
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 show :: proc(value: any) {}

 run :: proc() {
 	x<|> := 7
 	show(min(x, 9.0))
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 N :: 5

 run :: proc() -> f64 {
 	n<|> := N
 	return n / 2.0
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc() {
 	u<|>: Maybe(int) = 5
 	v, ok := u.?
 	_, _ = v, ok
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 Value :: union { int, f32 }

 run :: proc() {
 	u<|>: Value = 5
 	switch v in u {
 	case int:
 	case f32:
 	}
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc(n: int) {
 	one<|> := 1
 	switch n {
 	case 1:
 	case one:
 	}
 }
`)
}

@(test)
inline_variable_refuses_what_a_constant_cannot_do :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "indexed with a variable", `
 package game

 run :: proc() {
 	s<|> := [3]int{4, 5, 6}
 	for i in 0 ..< 3 {
 		_ = s[i]
 	}
 }
`)
	expect_refused_refactoring(t, INLINE, "indexed with a variable", `
 package game

 E :: enum { A, B }

 run :: proc(e: E) {
 	na<|>mes := [E]string{.A = "a", .B = "b"}
 	_ = names[e]
 }
`)
	expect_refused_refactoring(t, INLINE, "address is taken", `
 package game

 run :: proc() {
 	xs<|> := [3]int{4, 5, 6}
 	_ = xs[:]
 }
`)
	expect_refused_refactoring(t, INLINE, "out of range", `
 package game

 run :: proc(items: []int) {
 	at<|> := -1
 	_ = items[at]
 }
`)
}

@(test)
inline_variable_keeps_the_type_where_the_place_does_not_give_it :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game

 run :: proc() {
-	wid<|>th: [3]f32 = 1
-	doubled := width
+	doubled := ([3]f32)(1)
 	_ = doubled
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 run :: proc() {
-	co<|>unt := 7
-	ratio := f32(count)
+	ratio := f32(7)
 	_ = ratio
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 half :: proc(value: f32) -> f32 { return value }

 run :: proc(total: u8) {
-	st<|>ep: u8 = 3
-	_ = total + step
+	_ = total + 3
 }
`)
}

@(test)
inline_variable_sees_writes_to_memory_that_another_value_shares :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "may change what is read", `
 package game

 run :: proc() {
 	buffer := [4]u8{'a', 'b', 'c', 'd'}
 	s := string(buffer[:])
 	c<|> := s[0]
 	buffer[0] = 'x'
 	_ = c
 }
`)
	expect_refused_refactoring(t, INLINE, "may change what is read", `
 package game

 run :: proc() {
 	x := 1
 	p := &x
 	old<|> := p^
 	x = 2
 	_ = old
 }
`)
}

@(test)
inline_variable_does_not_move_a_loop_bound_into_the_loop :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "in between", `
 package game

 run :: proc(xs: ^[dynamic]int) {
 	for i, n<|> := 0, len(xs); i < n; i += 1 {
 		append(xs, i)
 	}
 }
`)
}

@(test)
extract_variable_keeps_a_constant_that_is_computed_with_others_a_constant :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game

 run :: proc() {
-	half := <sel|5|> / 2.0
+	VALUE :: 5
+	half := VALUE / 2.0
 	_ = half
 }
`, name = "VALUE")
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game

 run :: proc() {
-	level: u8 = u8(<sel|300|> - 100)
+	VALUE :: 300
+	level: u8 = u8(VALUE - 100)
 	_ = level
 }
`, name = "VALUE")
}

@(test)
extract_variable_keeps_a_constant_constant_where_its_type_would_not_fit :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game

 run :: proc(n: int) {
-	scaled := n * <sel|2.0|>
+	VALUE :: 2.0
+	scaled := n * VALUE
 	_ = scaled
 }
`, name = "VALUE")
}

@(test)
extract_variable_keeps_an_argument_that_the_compiler_wants_constant :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game

 first :: proc($N: int) -> int { return N }

 run :: proc() {
-	_ = first(<sel|3|>)
+	VALUE :: 3
+	_ = first(VALUE)
 }
`, name = "VALUE")
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game

 run :: proc(v: [4]f32) {
-	_ = swizzle(v, 0, <sel|2|>)
+	VALUE :: 2
+	_ = swizzle(v, 0, VALUE)
 }
`, name = "VALUE")
}

@(test)
extract_variable_writes_the_type_of_the_other_side_of_array_arithmetic :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(v: [3]f32) {
 	v := v
-	v *= <sel|2|>
+	factor: f32 = 2
+	v *= factor
 	_ = v
 }
`, name = "factor")
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(i: int) {
 	i := i
-	i >>= <sel|1|>
+	shift: uint = 1
+	i >>= shift
 }
`, name = "shift")
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc() {
-	x: u8 = <sel|size_of(int)|>
+	size: u8 = size_of(int)
+	x: u8 = size
 	_ = x
 }
`)
}

@(test)
extract_all_takes_only_what_needs_the_same_type :: proc(t: ^testing.T) {
	expect_no_code_action(t, EXTRACT + ", replace 2 occurrences", `
 package game

 run :: proc(n: f32, i: int) {
 	a := n * <|>2
 	b := i * 2
 	_, _ = a, b
 }
`)
	expect_no_code_action(t, EXTRACT + ", replace 3 occurrences", `
 package game

 run :: proc(b: [4]u8, x: u8) {
 	a: u8 = <|>0
 	for i in 0 ..< 4 {
 		_ = b[0]
 	}
 }
`)
}

@(test)
extract_all_puts_the_declaration_above_a_switch :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT + ", replace 2 occurrences", `
 package game

 use :: proc(value: int) {}

 run :: proc(n, k: int) {
-	switch n {
-	case 0:
-		use(<sel|k * 2|>)
-	case 1:
-		use(k * 2)
+	product := k * 2
+	switch n {
+	case 0:
+		use(product)
+	case 1:
+		use(product)
 	}
 }
`)
}

@(test)
extract_variable_leaves_a_result_that_is_passed_on :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "several values", `
 package game

 get :: proc(m: map[string]int) -> (int, bool) {
 	return <sel|m["a"]|>
 }
`)
	expect_no_code_action(t, EXTRACT, `
 package game

 T :: struct { f: proc(t: ^T) -> int }

 run :: proc(t: T) {
 	t-><|>f()
 }
`)
}

@(test)
inline_variable_leaves_a_name_that_each_target_declares :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "for some targets", `
 package game

 use :: proc(value: int) {}

 run :: proc() {
 	when ODIN_OS == .Windows {
 		m<|> := 1
 	} else {
 		m := 2
 	}
 	use(m)
 }
`)
	expect_refused_refactoring(t, INLINE, "for some targets", `
 package game

 use :: proc(value: int) {}

 run :: proc() {
 	when ODIN_OS == .Windows {
 		m := 1
 	} else {
 		m<|> := 2
 	}
 	use(m)
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 use :: proc(value: int) {}

 run :: proc() {
 	when ODIN_OS != .Windows {
-		m<|> := 2
-		use(m)
+		use(2)
 	}
 }
`)
}

@(test)
a_cursor_is_not_offered_what_nobody_would_expect :: proc(t: ^testing.T) {
	expect_no_code_action(t, EXTRACT, `
 package game

 run :: proc(xs: []int) {
 	x<|>s[0] = 1
 }
`)
	expect_no_code_action(t, EXTRACT, `
 package game

 pair :: proc() -> (int, int) { return 1, 2 }

 run :: proc() {
 	a, b := pa<|>ir()
 	_, _ = a, b
 }
`)
	expect_no_code_action(t, EXTRACT, `
 package game

 next :: proc() -> int { return 1 }

 LIMIT := nex<|>t()
`)
	expect_no_code_action(t, INLINE_CONSTANT, `
 package game

 run :: proc() {
 	_ = tr<|>ue
 }
`)
}

@(test)
inline_variable_sees_a_builtin_type_that_is_hidden_at_the_usage :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "'int' means something else", `
 package game

 use :: proc(value: any) {}

 run :: proc() {
 	x<|>: int = 1
 	{
 		int :: distinct u8
 		use(x)
 	}
 }
`)
	expect_refused_refactoring(t, INLINE, "'rawptr' means something else", `
 package game

 use :: proc(value: any) {}

 run :: proc(p: ^int) {
 	x<|>: rawptr = p
 	{
 		rawptr :: distinct u8
 		use(x)
 	}
 }
`)
}

@(test)
extract_variable_opens_up_a_block_that_is_on_one_line :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

-double :: proc(x: int) -> int {return <sel|x + x|>}
+double :: proc(x: int) -> int {
+	sum := x + x
+	return sum
+}
`, name = "sum")
	expect_refactoring(t, EXTRACT, `
 package game

 use :: proc(value: int) {}

 run :: proc(n: int) {
-	s := n; use(<sel|s * 2|>)
+	s := n
+	product := s * 2
+	use(product)
 }
`, name = "product")
}

@(test)
inline_variable_leaves_no_semicolon_behind :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game

 use :: proc(value: string) {}

 run :: proc() {
-	n := 1; s<|> := "7"
-	use(s)
-	_ = n
+	n := 1
+	use("7")
+	_ = n
 }
`)
}

@(test)
inline_variable_does_not_write_what_the_place_does_anyway :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game

 use :: proc(value: f32) {}

 run :: proc() {
-	x<|> := 7
-	use(f32(x))
+	use(f32(7))
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 Point :: struct { hp: int }

 run :: proc(ps: []Point, i: int) {
-	p<|> := &ps[i]
-	p.hp = 1
+	ps[i].hp = 1
 }
`)
}

@(test)
extract_variable_leaves_a_scalar_that_scales_a_matrix_a_constant :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_CONSTANT, `
 package game

 run :: proc(v: matrix[2, 2]f32) {
 	v := v
-	v = v * <sel|2|>
+	FACTOR :: 2
+	v = v * FACTOR
 	_ = v
 }
`, name = "FACTOR")
}

@(test)
extract_variable_makes_a_variable_of_an_argument_that_may_be_one :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 one :: proc(value: int) {}
 two :: proc(value: string) {}

 use :: proc{one, two}

 run :: proc(xs: ^[dynamic]int, x: int) {
-	use(<sel|5|>)
+	number := 5
+	use(number)
 }
`, name = "number")
	expect_refactoring(t, EXTRACT, `
 package game

 run :: proc(x: int) {
-	_ = clamp(x, <sel|0|>, 9)
+	low := 0
+	_ = clamp(x, low, 9)
 }
`, name = "low")
}

@(test)
extract_variable_makes_a_variable_of_an_argument_of_any_type :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game

 print :: proc(values: ..any) {}

 run :: proc() {
-	print(1, <sel|"hello"|>)
+	greeting := "hello"
+	print(1, greeting)
 }
`, name = "greeting")
	expect_refactoring(t, EXTRACT, `
 package game

 print :: proc(values: ..any) {}

 run :: proc() {
-	print(<sel|2 + 3|>)
+	sum := 2 + 3
+	print(sum)
 }
`, name = "sum")
}

@(test)
extract_all_stays_in_the_procedure_of_the_value :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT + ", replace 2 occurrences", `
 package game

 use :: proc(value: int) {}

 run :: proc(n: int) {
 	inner :: proc(m: int) -> int {
 		return 1
 	}
-	use(<sel|1|>)
-	use(1)
+	value := 1
+	use(value)
+	use(value)
 	use(inner(n))
 }
`)
}

@(test)
extract_all_declares_above_a_switch_that_compares_with_the_value :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT_CONSTANT + ", replace 2 occurrences", `
 package game

 use :: proc(value: rune) {}

 run :: proc(c: rune) {
-	switch c {
-	case <sel|'d'|>:
-		use('d')
+	LETTER :: 'd'
+	switch c {
+	case LETTER:
+		use(LETTER)
 	}
 }
`, name = "LETTER")
}

@(test)
extract_variable_writes_the_type_of_a_whole_number_written_with_an_exponent :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 run :: proc(a: f64) {
-	_ = a < <sel|1e21|>
+	limit: f64 = 1e21
+	_ = a < limit
 }
`, name = "limit")
}

@(test)
extract_variable_writes_the_type_a_choice_with_nil_needs :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 half :: proc(bits: i64, is_number: bool) -> Maybe(i64) {
-	return <sel|bits / 2 if is_number else nil|>
+	quotient: Maybe(i64) = bits / 2 if is_number else nil
+	return quotient
 }
`, name = "quotient")
}

@(test)
inline_variable_sees_writes_to_the_fields_of_an_any :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "assigned", `
 package game
 
 run :: proc(v: any, id: typeid) {
 	o<|>wn := v
 	own.id = id
 	_ = own
 }
`)
}

@(test)
extract_variable_writes_the_type_of_a_built_in_value :: proc(t: ^testing.T) {
	expect_refactoring(t, EXTRACT, `
 package game
 
 wide :: proc(arch: type_of(ODIN_ARCH)) -> bool {
-	return arch == <sel|.wasm64p32|>
+	wasm: type_of(ODIN_ARCH) = .wasm64p32
+	return arch == wasm
 }
`, name = "wasm")
}

@(test)
inline_variable_accepts_that_the_compiler_rounds_constants_differently :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game

 run :: proc() {
-	pri<|>ce := 19.99
-	_ = price * 100
+	_ = 19.99 * 100
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 run :: proc() {
-	wei<|>ght: f32 = 0.1
-	_ = weight * 3 > 0.3
+	_ = f32(0.1) * 3 > 0.3
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 run :: proc() {
-	st<|>ep: f16 = 0.1
-	_ = step * 3
+	_ = f16(0.1) * 3
 }
`)
}

@(test)
inline_variable_refuses_a_constant_that_would_overflow :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc() {
 	x<|> := 1e308
 	_ = x * 10
 }
`)
	expect_refused_refactoring(t, INLINE, FOLDED, `
 package game

 run :: proc() {
 	x<|>: f32 = 1e38
 	_ = x * 10
 }
`)
}

@(test)
inline_variable_lets_the_compiler_compute_the_same_result :: proc(t: ^testing.T) {
	expect_refactoring(t, INLINE, `
 package game

 half :: proc(value: f32) -> f32 { return value }

 run :: proc() {
-	wid<|>th: f32 = 5
-	_ = half(width / 2)
+	_ = half(f32(5) / 2)
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 run :: proc(x: int) -> int {
-	pad<|>ding := 8
-	return x + padding * 2
+	return x + 8 * 2
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 run :: proc() {
-	co<|>unt := 10
-	for i in 0 ..< count - 1 {
+	for i in 0 ..< 10 - 1 {
 		_ = i
 	}
-	if count > 3 {}
+	if 10 > 3 {}
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 E :: enum { A, B }

 show :: proc(a: f32, b: int, c: bool) {}

 run :: proc() {
-	si<|>ze := 8
-	show(f32(size) * 0.5, 0, false)
+	show(f32(8) * 0.5, 0, false)
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 E :: enum { A, B }

 show :: proc(a: int) {}

 run :: proc() {
-	c<|>: E = .B
-	show(int(c))
+	show(int(E.B))
 }
`)
	expect_refactoring(t, INLINE, `
 package game

 run :: proc() {
-	mo<|>de := "fast"
-	if mode == "fast" {}
+	if "fast" == "fast" {}
 }
`)
	expect_refused_refactoring(t, INLINE, "out of range", `
 package game

 run :: proc() {
 	n<|> := 4
 	items: [6]int
 	_ = items[n + 2]
 }
`)
	expect_refused_refactoring(t, INLINE, "division by zero", `
 package game

 run :: proc(x: int) {
 	n<|> := 4
 	_ = x / (n - 4)
 }
`)
}
