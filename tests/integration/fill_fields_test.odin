package integration_tests

import "../../src/lsp"
import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
PROGRAM :: `package main

import "core:fmt"
import "core:mem"

Id :: distinct int
Name :: distinct string
Color :: enum { Red, Green }
Offset :: enum { Low = -1, Middle, High }
Level :: enum { First = 1, Second }
Shape :: union { int, f32 }
Always :: union #no_nil { int, f32 }
Point :: struct { x, y: int }
Entity :: struct { using position: Point, id: Id }
Holder :: struct { using entity: Entity, lives: int }
Header :: bit_field u16 { length: int | 12, last: bool | 1, color: Color | 1 }
Box :: struct($T: typeid) { item: T, items: []T }
Nothing :: struct {}

All :: struct {
	id: Id, ratio: f32, z: complex64, spin: quaternion128, letter: rune, address: uintptr,
	ready: bool, wide: b32,
	name: Name, label: cstring, utf: string16, utf_label: cstring16,
	raw: rawptr, next: ^All, many: [^]int, items: []int, list: [dynamic]int, fixed: [dynamic; 4]int,
	lookup: map[int]int, call: proc(), anything: any, kind: typeid, shape: Shape, always: Always,
	color: Color, offset: Offset, level: Level, nothing: Nothing, big: i128, half: f16, order: u32be,
	point: Point, grid: [3]int, flags: bit_set[Color], transform: matrix[2, 2]f32, by_color: [Color]int,
	lanes: #simd[4]f32, columns: #soa[2]Point, column: #soa^#soa[2]Point,
}

make_box :: proc($T: typeid) -> Box(T) {
	return Box(T){}
}

Unnamed :: enum { _, Named }
Kinds :: struct { unnamed: Unnamed }

everything := All{}
CONSTANT :: All{}

choose :: proc(choice: int, fallback := All{}) {
	@(static) kept := All{}
	switch choice {
	case 0:
		in_case := Kinds{}
		fmt.println(in_case)
	}
	fmt.println(kept, fallback)
}

main :: proc() {
	fmt.println(everything, CONSTANT)
	choose(0)
	all := All{}
	holder := Holder{lives = 3}
	partly := Holder{x = 1}
	points := []Point{{y = 2}}
	header := Header{length = 4}
	arena := mem.Arena{}
	info := fmt.Info{}
	boxed := Box(string){}
	ready := true
	chosen: Point
	if ready do chosen = Point{}
	spread := Entity{
		id = 2 // two
	}
	fmt.println(all)
	fmt.println(holder, partly, points, header.length, header.last, header.color)
	fmt.println(arena, info, boxed, make_box(int), chosen, spread)
}
`

@(private = "file", rodata)
places := []string {
	"Box(T){",
	"all := All{",
	"everything := All{",
	"CONSTANT :: All{",
	"fallback := All{",
	"kept := All{",
	"in_case := Kinds{",
	"Holder{lives = 3",
	"Holder{x = 1",
	"[]Point{{",
	"Header{length = 4",
	"mem.Arena{",
	"fmt.Info{",
	"Box(string){",
	"chosen = Point{",
	"Entity{\n",
}

@(test)
filled_programs_compile_and_print_the_same :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	filled := PROGRAM
	for place in places {
		marked, _ := strings.replace(filled, place, strings.concatenate({place, "<|>"}), 1)
		filled = testkit.code_after_refactoring(t, "Fill missing struct fields", marked)
		if filled == "" {
			testing.expectf(t, false, "nothing was filled at %q:\n%s", place, marked)
			return
		}
	}
	testing.expect_value(t, output_of_program(t, filled), output_of_program(t, PROGRAM))
}

@(private = "file")
output_of_program :: proc(t: ^testing.T, code: string) -> string {
	files, _ := testkit.parse_project(code)
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	program := testkit.path_in(directory, "program.bin")
	state, output, errors, _ := os.process_exec({command = {"odin", "run", directory, strings.concatenate({"-out:", program})}}, context.allocator)
	testing.expectf(t, state.success, "the program does not run:\n%s\n%s", code, string(errors))
	return string(output)
}

@(test)
filling_is_answered_at_every_stage_of_typing_a_literal :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	HEADER :: "package game\n\nPoint :: struct { x, y: int }\nLine :: struct { from, to: Point }\n\nrun :: proc() {\n\t"
	FOOTER :: "\n}\n\nafter :: proc() {}\n"
	typed := "line := Line{from = {x = 1, y = 2}, to = {}}"
	files, _ := testkit.parse_project(HEADER)
	client := testkit.start_in_process_server(t, files, testkit.default_options())
	defer testkit.disconnect(client)
	offered := 0
	for length in 0 ..= len(typed) {
		open := strings.count(typed[:length], "{") - strings.count(typed[:length], "}")
		for closing in ([]string{"", strings.repeat("}", open)}) {
			code := strings.concatenate({HEADER, typed[:length], closing, FOOTER})
			testkit.change_document(client, "main.odin", code)
			place := lsp.Position{6, u32(1 + length)}
			params := lsp.Code_Action_Params {
				text_document = {testkit.uri_in(client, "main.odin")},
				range         = {place, place},
			}
			params.ctx.only = {lsp.REFACTOR_REWRITE}
			actions, answered := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
			testing.expectf(t, answered, "no answer for:\n%s", code)
			offered += len(actions)
			for action in actions {
				resolved, is_resolved := testkit.request_result(client, "codeAction/resolve", action, lsp.Code_Action)
				testing.expectf(t, is_resolved && resolved.edit != nil, "no edit for:\n%s", code)
			}
		}
	}
	testing.expect(t, offered > 0, "the fields were never offered")
}
