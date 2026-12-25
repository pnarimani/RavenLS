package integration_tests

import "../../src/lsp"
import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
CALLBACKS :: `package main

import "core:fmt"

Handler :: struct {
	on_event: proc(value: int),
	method:   proc(handler: ^Handler, value: int),
}

show :: proc(value: int) { fmt.println(value) }
method :: proc(handler: ^Handler, value: int) { show(value) }
show_both :: proc{show}
show_any :: proc(value: $T) { fmt.println(value) }

direct :: proc "c" () {
	show(1)
}

loose :: proc "contextless" () {
	show_both(2)
}

callback :: proc "system" () {
	show_any(3)
}

pointed :: proc "cdecl" (handler: ^Handler) {
	handler.on_event(4)
}

arrow :: proc "c" (handler: ^Handler) {
	handler->method(5)
}

appending :: proc "c" () {
	values: [dynamic]int
	append(&values, 6)
	fmt.println(values[:])
	delete(values)
}

asserting :: proc "c" () {
	assert(1 + 1 == 2)
	fmt.println(7)
}

reading :: proc "c" () {
	index := context.user_index
	fmt.println(index + 8)
}

writing :: proc "c" () {
	context.user_index = 9
}

one_line :: proc "c" () { show(10) }

done :: proc "c" () do show(11)

commented :: proc "c" () { // called by the library
    // with spaces
    show(12)
}

crowded :: proc "c" () {show(13)
}

nested :: proc() {
	inner := proc "c" () {
		if true {
			show(14)
		}
	}
	inner()
}

main :: proc() {
	handler := Handler{show, method}
	direct()
	loose()
	callback()
	pointed(&handler)
	arrow(&handler)
	appending()
	asserting()
	reading()
	writing()
	one_line()
	done()
	commented()
	crowded()
	nested()
}
`

@(private = "file", rodata)
PLACES := []string {
	"sh<|>ow(1)",
	"show_b<|>oth(2)",
	"show_a<|>ny(3)",
	"handler.on_e<|>vent(4)",
	"handler->meth<|>od(5)",
	"app<|>end(&values, 6)",
	"ass<|>ert(1 + 1",
	"index := con<|>text",
	"con<|>text.user_index = 9",
	"sh<|>ow(10)",
	"sh<|>ow(11)",
	"sh<|>ow(12)",
	"sh<|>ow(13)",
	"sh<|>ow(14)",
}

@(test)
programs_with_the_added_context_compile_and_run :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	expect_fixed_program(t, CALLBACKS, "Add 'context = runtime.default_context()'", PLACES, "1\n2\n3\n4\n5\n[6]\n7\n8\n10\n11\n12\n13\n14\n")
}

@(test)
programs_that_already_use_the_name_runtime_compile_with_the_added_context :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	PROGRAM :: `package main

import "core:fmt"

runtime :: 1

callback :: proc "c" () {
	fmt.println(runtime)
}

main :: proc() { callback() }
`
	expect_fixed_program(t, PROGRAM, "Add 'context = base_runtime.default_context()'", {"fmt.print<|>ln"}, "1\n")
}

@(test)
programs_that_import_the_runtime_without_a_name_compile_with_the_added_context :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	PROGRAM :: `package main

import _ "base:runtime"
import "core:fmt"

callback :: proc "c" () {
	fmt.println(1)
}

main :: proc() { callback() }
`
	expect_fixed_program(t, PROGRAM, "Add 'context = runtime.default_context()'", {"fmt.print<|>ln"}, "1\n")
}

@(private = "file")
expect_fixed_program :: proc(t: ^testing.T, program, title: string, places: []string, output: string) {
	_, before := run_program(t, program)
	testing.expectf(t, !before.success, "the program runs without the fix:\n%s", program)
	code := program
	for place in places {
		written, _ := strings.remove(place, "<|>", 1)
		marked, count := strings.replace(code, written, place, 1)
		testing.expectf(t, strings.contains(marked, place), "%q is not in the program %d", written, count)
		code = testkit.code_after_code_action(t, lsp.QUICK_FIX, title, marked)
	}
	printed, after := run_program(t, code)
	testing.expectf(t, after.success, "the fixed program does not run:\n%s", code)
	testing.expectf(t, printed == output, "the fixed program prints %q instead of %q:\n%s", printed, output, code)
}

@(private = "file")
run_program :: proc(t: ^testing.T, code: string) -> (string, os.Process_State) {
	files, _ := testkit.parse_project(code)
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	program := testkit.path_in(directory, "program.bin")
	state, output, _, problem := os.process_exec({command = {"odin", "run", directory, strings.concatenate({"-out:", program})}}, context.allocator)
	testing.expectf(t, problem == nil, "odin cannot be run: %v", problem)
	return string(output), state
}
