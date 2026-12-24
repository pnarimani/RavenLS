package unit_tests

import "core:testing"

@(test)
formatting_puts_one_space_after_commas_and_colons :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-Player :: struct {health :int,name:string }
-spawn :: proc(kind : Kind ,count:=1)->int{return place(kind ,count)}
+Player :: struct {health: int, name: string}
+spawn :: proc(kind: Kind, count := 1) -> int { return place(kind, count) }
`)
}

@(test)
formatting_spaces_declarations_and_assignments :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-LIMIT::10
-speed:f32=2
-lives:int:3
+LIMIT :: 10
+speed: f32 = 2
+lives: int : 3
 main :: proc() {
-	total:=0
-	total+=1
-	total=2
-	first,second:=split()
+	total := 0
+	total += 1
+	total = 2
+	first, second := split()
 }
`)
}

@(test)
formatting_spaces_comparisons_but_respects_dense_arithmetic :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
-	if a<b&&c==d||e!=f {
-		x = a*b + c -d
+	if a < b && c == d || e != f {
+		x = a*b + c - d
 		y = a+b
-		z = a<<2 |b
+		z = a<<2 | b
 	}
-	for i in 0..< 4 {}
+	for i in 0 ..< 4 {}
 	for i in 0..<4 {}
 	for i in 0 ..= 4 {}
 }
`)
}

@(test)
formatting_joins_unary_operators_with_their_operand :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
-	x := - a
-	y := & b
-	z := ! c
-	w := ~ d
-	draw(- 1, & x, .. rest)
-	p ^ = q ^
-	n := - - a
+	x := -a
+	y := &b
+	z := !c
+	w := ~d
+	draw(-1, &x, ..rest)
+	p^ = q^
+	n := - -a
 	m := a * -b
 	r := cast(int)-a
 	s := cast(int) -a
 }
`)
}

@(test)
formatting_joins_types_and_brackets :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-a: [ ] int
-b: ^ [4] ^ Player
-c: map [string] [dynamic] int
-d: bit_set [Kind;u8]
-e: # soa [4]Player
-f: [^] struct{x: int}
-g: Maybe ( int )
-h: matrix [2,2] f32
+a: []int
+b: ^[4]^Player
+c: map[string][dynamic]int
+d: bit_set[Kind; u8]
+e: #soa[4]Player
+f: [^]struct {x: int}
+g: Maybe(int)
+h: matrix[2, 2]f32
 i: #sparse [Kind]int
 j :: proc(a: $T/[]$E, #any_int b: int, #no_alias c: ^int)
`)
}

@(test)
formatting_joins_calls_selectors_and_indexes :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
-	start (1) [ 2 ] . x ( )
-	y := value . (int)
-	z := value . ?
-	window -> show ()
-	part := list[1 :2]
+	start(1)[2].x()
+	y := value.(int)
+	z := value.?
+	window->show()
+	part := list[1 : 2]
 	rest := list[1:]
-	rest = list[1 : ]
+	rest = list[1:]
 	part = list[a + 1 : b]
-	kind = . Fast
+	kind = .Fast
 	kind = value ? .Fast : .Slow
 }
`)
}

@(test)
formatting_keeps_padding_inside_of_braces_even :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-a := Point { 1, 2}
-b := Point{1, 2 }
-c := Point{ }
+a := Point {1, 2}
+b := Point{1, 2}
+c := Point{}
 d := Point{ x = 1 }
-draw :: proc() {run()}
+draw :: proc() { run() }
 group :: proc{draw, run}
 other :: proc {draw, run}
 dense := [?]Flags{{.A,.B}, {.C, .D}}
-call :: draw(.A,.B)
+call :: draw(.A, .B)
`)
}

@(test)
formatting_spaces_keywords_and_blocks :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 main :: proc() {
-	if(ready){
+	if (ready) {
 		run()
-	}else{
+	} else {
 		stop()
 	}
-	for i:=0;i<3;i+=1{}
+	for i := 0; i < 3; i += 1 {}
 	for ;; {}
-	for ;ready; {}
+	for ; ready; {}
-	x := a  if b  else c
-	y := (a)or_else(b)
+	x := a if b else c
+	y := (a) or_else (b)
 	z := cast(int)a + transmute(int) b
 	defer free(x)
-	switch kind{case.Fast:run()
+	switch kind { case .Fast: run()
 	case: }
 }
`)
}

@(test)
formatting_spaces_directives_attributes_and_conventions :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-@ (private = "file" )
+@(private = "file")
 @(link_name="run")
-run :: proc"c"( data: rawptr) ---
-size :: # force_inline proc( )-> int { return #load ("x") }
+run :: proc "c" (data: rawptr) ---
+size :: #force_inline proc() -> int { return #load("x") }
 @test
-check :: proc() #no_bounds_check{}
+check :: proc() #no_bounds_check {}
`)
}

@(test)
formatting_separates_comments_from_code :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-score := 1// points
+score := 1 // points
 lives := 3  // two spaces are fine
 draw :: proc(/* nothing */) {}
 move :: proc(x: int /* in meters */, y: int/**/) {}
`)
}

@(test)
formatting_leaves_the_words_of_assembly_alone :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 divide :: asm(u1, u0, v: u64) -> (q, r: u64) [
-	  u0->q = %rax,
+	u0->q = %rax,
 	u1 -> r = %rdx,
 ] {
-  mov  %rax,[u0+4]
-  div v
+	mov  %rax,[u0+4]
+	div v
 }
`)
}

@(test)
formatting_reads_a_directive_as_a_value_before_an_operator :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

-PATH :: #directory+ "game"
+PATH :: #directory + "game"
`)
}

@(test)
formatting_keeps_a_diverging_result_apart_from_the_body :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

exit :: proc(code: int) -> ! {
	stop(code)
}
`)
}

@(test)
formatting_reads_a_typed_constant_as_a_value_and_no_label :: proc(t: ^testing.T) {
	expect_no_formatting(t, `
package game

ROW: Row : {12, 12}

main :: proc() {
	outer: { stop() }
	add(struct{}{}, struct {}{})
}
`)
}

@(test)
enum_values_written_without_spaces_stay_dense :: proc(t: ^testing.T) {
	expect_formatting(t, `
 package game

 Key :: enum {
 	Up=0,
-	Down =1,
+	Down = 1,
-	Left= 2 - 1,
+	Left = 2 - 1,
 }
`)
}
