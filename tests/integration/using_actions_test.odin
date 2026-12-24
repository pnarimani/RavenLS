package integration_tests

import "../testkit"
import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
PROGRAM :: `package main

import "core:fmt"

Point :: struct { x, y: int }
Nested :: struct { inner: Point }
Direction :: enum { North, South }

print :: proc(values: ..any) { fmt.println(..values) }
bump :: proc(value: ^int) { value^ += 1 }

simple :: proc(point: Point) {
	using point
	print(x, y)
}

loop :: proc(point: Point) {
	using point
	for y in 0..<x { print(y) }
}

shadow :: proc(point: Point) {
	point := point
	using point
	if x > 1 { x := x + 1; print(x) }
	bump(&y)
	print(x, y)
}

declaration :: proc() {
	using point := Point{1, 2}
	x += y
	point.x *= 2
	print(point)
}

enumeration :: proc() {
	using Direction
	facing := North
	costs := [Direction]int{North = 1, South = 2}
	switch facing { case North: print(South, costs); case .South: }
}

nesting :: proc(nested: Nested) {
	using nested.inner
	print(x + y)
}

library :: proc() {
	using fmt
	println(1)
}

parameter :: proc(using point: ^Point) {
	x += 1
	print(Point{x = y, y = x})
}

main :: proc() {
	point := Point{3, 4}
	simple(point)
	loop(point)
	shadow(point)
	declaration()
	enumeration()
	nesting({point})
	library()
	parameter(&point)
	print(point)
}
`

@(test)
rewritten_programs_compile_and_print_the_same :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	rewritten := PROGRAM
	for _ in 0 ..< strings.count(PROGRAM, "using") {
		marked, _ := strings.replace(rewritten, "using", "us<|>ing", 1)
		rewritten = testkit.code_after_refactoring(t, "Replace 'using' with explicit names", marked)
	}
	testing.expectf(t, !strings.contains(rewritten, "using"), "using is still there:\n%s", rewritten)
	enabled := strings.concatenate({"#+feature using-stmt\n", PROGRAM})
	testing.expect_value(t, output_of(t, rewritten), output_of(t, enabled))
}

PROCEDURES_WITH_USING :: #config(PROCEDURES_WITH_USING, 60)

@(private = "file")
SURROUNDINGS :: `package main

import "core:fmt"

Point :: struct { x, y: int }
Value :: union { int, string }
Button :: struct { size: int, press: proc(button: ^Button, times: int) -> int }
Holder :: struct { using point: Point, k: string, items: [3]int, u: Value, button: Button, lookup: map[string]int }
Box :: struct { holder: Holder, k: int }

k := "global"
x :: "outer"
y :: 1.5

shared: Holder

out :: proc(values: ..any) { fmt.println(..values) }
bump :: proc(value: ^int) { value^ += 1 }
sum :: proc(x, y: int) -> int { return x * 10 + y }
press :: proc(button: ^Button, times: int) -> int { return button.size * times }
fresh :: proc() -> Holder { return {point = {1, 2}, k = "a", items = {3, 4, 5}, u = 6, button = {7, press}, lookup = {"a" = 1}} }
`

@(private = "file", rodata)
beginnings := [][2]string {
	{"p := fresh(); using p", "p"},
	{"p := fresh(); using p.point; k, items, u, button := p.k, p.items, p.u, p.button", "p"},
	{"value := fresh(); p := &value; using p", "p"},
	{"using p := fresh()", "p"},
	{"p := Box{holder = fresh()}; using p.holder", "p.holder"},
	{"shared = fresh(); using shared", "shared"},
}

@(private = "file", rodata)
statements := []string {
	"out(x, y, k)",
	"x += 1; y -= x",
	"x, y = y, x",
	"x := x + 1; out(x)",
	"x, y := y, x; out(x, y)",
	"for x in 0..<y { out(x) }",
	"for item, i in items { out(item, i, x) }",
	"for &item in items { item += x }",
	"for x := y; x < 5; x += 1 { out(x) }",
	"if y := x; y > 1 { out(y) } else { out(x, y) }",
	"out(map[string]int{k = x})",
	"out([3]int{0 = y, 2 = x}, Point{x = y, y = x}, Point{x, y})",
	"switch u in u { case int: out(u, x); case string: out(u, y) }",
	"switch v in u { case int: out(v); case string: out(v, u) }",
	"out(button->press(x), button.press(&button, y))",
	"out(sum(x = y, y = x), sum(x, y))",
	"twice := proc(x: int) -> int { return x * 2 }; out(twice(y))",
	"out(offset_of(Point, y), size_of(x))",
	"bump(&y); out(-x, &y != nil)",
	"items[abs(x) % 3] = y; out(items[:2], items)",
	"when ODIN_OS == .Windows { x := 9; out(x, y) } else { x += 2 }",
	"defer out(x); x += 1",
	"loop: for { y += 1; if y > 5 { break loop } }",
	"switch x { case 1: out(k); case 2 ..= 9: out(y); case: out(k, y) }",
	"Pair :: struct { x: int, k: string }; out(Pair{x = x, k = k})",
	"p := 5; out(p)",
	"k := k; out(k, len(k))",
	"out(x if x > 2 else y, f32(x), cast(i32)y, u.(int) or_else 0)",
	"y: type_of(x) = x; out(y)",
}

@(test)
rewritten_random_procedures_print_the_same :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	b := strings.builder_make()
	strings.write_string(&b, SURROUNDINGS)
	drawn := slice.clone(statements)
	for i in 0 ..< PROCEDURES_WITH_USING {
		beginning := rand.choice(beginnings)
		fmt.sbprintf(&b, "\nrun_%d :: proc() {{\n\t%s\n", i, beginning[0])
		rand.shuffle(drawn)
		for statement in drawn[:4] {
			fmt.sbprintf(&b, "\t{{ %s }}\n", statement)
		}
		fmt.sbprintf(&b, "\tresult := %s; out(result.x, result.y, result.k, result.items)\n}}\n", beginning[1])
	}
	strings.write_string(&b, "\nmain :: proc() {\n")
	for i in 0 ..< PROCEDURES_WITH_USING {
		fmt.sbprintf(&b, "\trun_%d()\n", i)
	}
	strings.write_string(&b, "}\n")
	original := strings.to_string(b)
	rewritten := original
	for _ in 0 ..< PROCEDURES_WITH_USING {
		start := strings.last_index(rewritten, "using ")
		marked := strings.concatenate({rewritten[:start], "us<|>", rewritten[start + 2:]})
		rewritten = testkit.code_after_refactoring(t, "Replace 'using' with explicit names", marked)
		if rewritten == "" {
			testing.expectf(t, false, "using was not replaced:\n%s", marked)
			return
		}
	}
	HEADER :: "#+feature using-stmt dynamic-literals\n"
	before, after := output_of(t, strings.concatenate({HEADER, original})), output_of(t, strings.concatenate({HEADER, rewritten}))
	testing.expectf(t, before == after, "the rewritten program prints something else:\n%s\n--- original\n%s", rewritten, original)
}

@(private = "file")
output_of :: proc(t: ^testing.T, code: string) -> string {
	files, _ := testkit.parse_project(code)
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	program := testkit.path_in(directory, "program.bin")
	state, output, errors, _ := os.process_exec({command = {"odin", "run", directory, strings.concatenate({"-out:", program})}}, context.allocator)
	testing.expectf(t, state.success, "the program does not run:\n%s\n%s", code, string(errors))
	return string(output)
}

@(test)
quick_fix_is_offered_in_unfinished_code :: proc(t: ^testing.T) {
	for ending in ([]string{"", "\n}\n", "\n\tprint(x\n}\n"}) {
		source := strings.concatenate({"package game\n\nPoint :: struct { x: int }\n\nmain :: proc(point: Point) {\n\tusing poi<|>nt", ending}, context.temp_allocator)
		before, _ := strings.replace(source, "\n", "\n ", -1, context.temp_allocator)
		expect_quick_fix(t, "Enable 'using' statements in this file", strings.concatenate({"\n+#+feature using-stmt\n ", before}, context.temp_allocator))
	}
}
