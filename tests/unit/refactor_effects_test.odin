package unit_tests

import "core:testing"

CHANGED :: "changed in between"
MAY_CHANGE :: "may change what is read"
BETWEEN :: "code in between"

@(test)
refactorings_see_reads_through_a_pointer_that_using_hides :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 Base :: struct { pos: int }
 Entity :: struct { using base: ^Base }

 run :: proc(e: Entity, b: ^Base) {
 	o<|>ld := e.pos
 	b.pos = 7
 	_ = old
 }
`)
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 Base :: struct { pos: int }
 Entity :: struct { using base: ^Base }

 run :: proc(e: Entity, b: ^Base) {
 	o<|>ld := b.pos
 	e.pos = 7
 	_ = old
 }
`)
	expect_refused_refactoring(t, INLINE, CHANGED, `
 package game

 V :: struct { x: int }

 run :: proc() {
 	v := V{1}
 	using v
 	o<|>ld := v.x
 	x = 9
 	_ = old
 }
`)
	expect_refused_refactoring(t, INLINE, CHANGED, `
 package game

 V :: struct { x: int }

 run :: proc() {
 	v := V{1}
 	using v
 	o<|>ld := x
 	v.x = 9
 	_ = old
 }
`)
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 V :: struct { x: int }

 run :: proc(p: ^V, q: ^V) {
 	using p
 	o<|>ld := x
 	q.x = 9
 	_ = old
 }
`)
}

@(test)
refactorings_see_memory_that_strings_maps_and_any_share :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 run :: proc(buffer: []u8) {
 	s := string(buffer)
 	c<|> := s[0]
 	buffer[0] = 'x'
 	_ = c
 }
`)
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 run :: proc(buffer: []u8) {
 	s := string(buffer)
 	is_f<|>irst := s == "abcd"
 	buffer[0] = 'x'
 	_ = is_first
 }
`)
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 Named :: struct { name: string }

 run :: proc(a, b: Named, buffer: []u8) {
 	is_s<|>ame := a == b
 	buffer[0] = 'x'
 	_ = is_same
 }
`)
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 remove :: proc(m: ^map[string]int) {}

 run :: proc(w: map[string]int) {
 	w := w
 	m := w
 	h<|>as := "b" in m
 	remove(&w)
 	_ = has
 }
`)
	expect_refused_refactoring(t, INLINE, CHANGED, `
 package game

 run :: proc() {
 	x := 1
 	a: any = x
 	n<|> := a.(int)
 	x = 5
 	_ = n
 }
`)
}

@(test)
refactorings_see_what_calls_and_returns_write_without_naming_it :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "in between", `
 package game

 Counter :: struct { count: int, bump: proc(c: ^Counter) }

 run :: proc(bump: proc(c: ^Counter)) {
 	c := Counter{1, bump}
 	o<|>ld := c.count
 	c->bump()
 	_ = old
 }
`)
	expect_refused_refactoring(t, INLINE, CHANGED, `
 package game

 show :: proc(n: int) {}

 run :: proc() -> (n: int) {
 	n = 1
 	o<|>ld := n
 	defer show(old)
 	return 5
 }
`)
}

@(test)
inline_variable_keeps_the_order_in_which_things_are_evaluated :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "in between", `
 package game

 push :: proc(xs: ^[dynamic]int, x: int) {}

 run :: proc(xs: ^[dynamic]int) {
 	ys: [dynamic]int
 	n<|> := len(ys)
 	for i in 0 ..< n {
 		push(&ys, i)
 	}
 }
`)
	expect_refused_refactoring(t, INLINE, CHANGED, `
 package game

 run :: proc() {
 	xs := [3]int{1, 2, 3}
 	y<|>s := xs
 	for y in ys {
 		xs[1] = y
 	}
 }
`)
	expect_refused_refactoring(t, INLINE, BETWEEN, `
 package game

 bump :: proc(x: ^int) -> int { return 0 }

 run :: proc() {
 	x := 1
 	n<|> := bump(&x)
 	y := x
 	_ = n + y
 }
`)
	expect_refused_refactoring(t, INLINE, "may change what is read", `
 package game

 bump :: proc(x: ^int) -> int { return 0 }

 run :: proc() {
 	x := 1
 	n<|> := bump(&x)
 	y := x * 10 + n
 	_ = y
 }
`)
	expect_refused_refactoring(t, INLINE, "may change what is read", `
 package game

 bump :: proc(i: ^int) -> int { return 0 }

 run :: proc(a: []int) {
 	i := 0
 	n<|> := bump(&i)
 	a[i] = n
 }
`)
	expect_refused_refactoring(t, INLINE, "in between", `
 package game

 next :: proc() -> int { return 0 }

 run :: proc() {
 	a<|>, b := next(), next()
 	_ = a
 	_ = b
 }
`)
	expect_refused_refactoring(t, INLINE, "in between", `
 package game

 bump :: proc(x: ^int) -> int { return 0 }

 run :: proc() {
 	x := 1
 	a<|>, b := x, bump(&x)
 	_ = a + b
 }
`)
	expect_refused_refactoring(t, INLINE, "only sometimes or more than once", `
 package game

 next :: proc() -> int { return 0 }
 show :: proc(n: int) {}

 run :: proc() {
 	fir<|>st := next()
 	defer show(first)
 }
`)
	expect_refused_refactoring(t, INLINE, "runs something at the end", `
 package game

 finish :: proc() {}

 @(deferred_none = finish)
 guard :: proc() {}

 run :: proc() {
 	f<|> := guard
 	f()
 }
`)
}

@(test)
extract_variable_keeps_the_order_in_which_things_are_evaluated :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, EXTRACT, "may change what is read before it", `
 package game

 bump :: proc(x: ^int) -> int { return 0 }

 run :: proc() {
 	x := 1
 	_ = x * 10 + <sel|bump(&x)|>
 }
`)
	expect_refused_refactoring(t, EXTRACT, "may change what is read before it", `
 package game

 bump :: proc(x: ^int) -> int { return 0 }

 run :: proc() -> (int, int) {
 	x := 1
 	return x, <sel|bump(&x)|>
 }
`)
	expect_refused_refactoring(t, EXTRACT, "may change what is read before it", `
 package game

 P :: struct { a, b: int }

 bump :: proc(x: ^int) -> int { return 0 }

 run :: proc() {
 	x := 1
 	_ = P{a = x, b = <sel|bump(&x)|>}
 }
`)
	expect_refused_refactoring(t, EXTRACT, "may change what is read before it", `
 package game

 bump :: proc(x: ^int) -> int { return 0 }

 run :: proc() {
 	x, y := 1, 2
 	x, y = y + x, <sel|bump(&x)|>
 }
`)
	expect_refused_refactoring(t, EXTRACT, "is called before it", `
 package game

 counter: int

 change :: proc() -> int { return 0 }

 run :: proc() {
 	_ = change() + <sel|counter|> * 2
 }
`)
	expect_refused_refactoring(t, EXTRACT, "is called before it", `
 package game

 counter: int

 change :: proc() -> int { return 0 }

 run :: proc() {
 	_ = <sel|counter * 2|> if change() > 0 else 0
 }
`)
	expect_refused_refactoring(t, EXTRACT, "only evaluated sometimes", `
 package game

 Base :: struct { pos: int }
 Entity :: struct { using base: ^Base }

 run :: proc(e: Entity) -> bool {
 	return e.base != nil && <sel|e.pos|> > 1
 }
`)
	expect_refused_refactoring(t, EXTRACT, "only evaluated sometimes", `
 package game

 run :: proc(m: matrix[2, 2]f32, n: int) -> bool {
 	return n < 2 && <sel|m[n, 0]|> == 0
 }
`)
}

@(test)
extract_all_does_not_cross_a_write_through_something_shared :: proc(t: ^testing.T) {
	expect_no_code_action(t, EXTRACT + ", replace 2 occurrences", `
 package game

 show :: proc(b: bool) {}

 run :: proc(buffer: []u8) {
 	s := string(buffer)
 	show(<sel|s == "abcd"|>)
 	buffer[0] = 'x'
 	show(s == "abcd")
 }
`)
	expect_no_code_action(t, EXTRACT + ", replace 2 occurrences", `
 package game

 Base :: struct { pos: int }
 Entity :: struct { using base: ^Base }

 show :: proc(n: int) {}

 run :: proc(e: Entity, b: ^Base) {
 	show(<sel|e.pos + 1|>)
 	b.pos = 7
 	show(e.pos + 1)
 }
`)
	expect_no_code_action(t, EXTRACT + ", replace 2 occurrences", `
 package game

 Counter :: struct { count: int, bump: proc(c: ^Counter) }

 show :: proc(n: int) {}

 run :: proc(bump: proc(c: ^Counter)) {
 	c := Counter{1, bump}
 	show(<sel|c.count + 1|>)
 	c->bump()
 	show(c.count + 1)
 }
`)
}

@(test)
refactorings_leave_code_that_means_its_own_place_where_it_is :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, "would mean another place", `
 package game

 show :: proc(line: int) {}

 run :: proc() {
 	li<|>ne := #line
 	show(line)
 }
`)
	expect_refused_refactoring(t, EXTRACT, "would mean another place", `
 package game

 show :: proc(line: int) {}

 run :: proc() {
 	show(<sel|#line|>)
 }
`)
}

@(test)
refactorings_see_that_comparing_a_union_reads_the_strings_it_holds :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 U :: union {int, string}

 run :: proc() {
 	buffer := [2]u8{'a', 'b'}
 	u: U = string(buffer[:])
 	o<|>ld := u == U("ab")
 	buffer[0] = 'x'
 	_ = old
 }
`)
}

@(test)
refactorings_see_writes_to_locals_that_outlive_the_call :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, CHANGED, `
 package game

 next :: proc() -> int {
 	@(static) counter: int
 	i<|>d := counter
 	counter += 1
 	return id
 }
`)
	expect_refused_refactoring(t, INLINE, CHANGED, `
 package game

 next :: proc() -> int {
 	@(thread_local) counter: int
 	i<|>d := counter
 	counter += 1
 	return id
 }
`)
}

@(test)
refactorings_see_writes_through_a_value_that_was_boxed :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 run :: proc() {
 	x := 1
 	a: any = x
 	o<|>ld := x
 	(^int)(a.data)^ = 9
 	_ = old
 }
`)
	expect_refused_refactoring(t, INLINE, CHANGED, `
 package game

 set :: proc(value: any) {}

 run :: proc() {
 	x := 1
 	o<|>ld := x
 	set(x)
 	_ = old
 }
`)
}

@(test)
refactorings_see_that_a_large_parameter_is_passed_by_reference :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, INLINE, MAY_CHANGE, `
 package game

 Big :: struct { a: [64]int }

 g: Big

 run :: proc(p: Big) {
 	o<|>ld := p.a[3]
 	g.a[3] = 9
 	_ = old
 }
`)
}
