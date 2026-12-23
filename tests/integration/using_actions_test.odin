package integration_tests

import "../testkit"
import "core:os"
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
