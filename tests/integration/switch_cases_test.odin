package integration_tests

import "../../src/lsp"
import "../testkit"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
FILL :: "Fill missing switch cases"

@(private = "file")
PARTIAL :: "Add #partial to switch"

@(private = "file")
PROGRAM :: `package main

import "core:encoding/json"
import "core:fmt"
import "core:os"

Color :: enum { Red, Green, Blue }
Shade :: distinct Color
Key :: enum i8 { Low = -1, A, B, C, D, E, Last = E, _, F }
FIRST :: Key.A
Point :: struct { x, y: int }
Value :: union { int, f32, string, Point, ^Point, []Point, [2]int, map[int]f32, proc(), Color }
Small :: union #no_nil { int, bool }
Result :: union($T: typeid) { T, string }
Holder :: struct { state: enum { Idle, Walking } }

colors :: proc(color: Color, shade: Shade) {
	#partial switch color {
	case .Green:
		fmt.println("green")
	}
	#partial switch shade {
	}
	label: #partial switch color {
	case .Red:
		break label
	}
}

keys :: proc(key: Key) {
	#partial switch key {
	case FIRST, Key.B:
		fmt.println("low")
	case .C ..< .D:
	case .Last:
		fmt.println("last")
	}
}

values :: proc(value: Value, pointer: ^Value) {
	#partial switch v in value {
	case f32:
		fmt.println("float", v)
	case []Point:
	}
	#partial switch &v in pointer {
	case string:
		fmt.println("text", v)
	}
}

others :: proc(small: Small, result: Result(int), holder: ^Holder) {
	#partial switch _ in small {
	}
	#partial switch v in result {
	case int:
		fmt.println("result", v)
	}
	#partial switch holder.state {
	}
	#partial switch ODIN_OS {
	}
}

libraries :: proc(parsed: json.Value, failure: os.Error) {
	#partial switch v in parsed {
	case json.Integer:
		fmt.println("integer", v)
	}
	#partial switch _ in failure {
	}
	#partial switch info in type_info_of(Point).variant {
	}
}

defaults :: proc(color: Color) {
	#partial switch color {
	case .Red:
		fmt.println("red")
		fallthrough
	// the rest
	case:
		fmt.println("rest")
	}
}

main :: proc() {
	point := Point{1, 2}
	value: Value = f32(2)
	other: Value = "hello"
	colors(.Green, .Blue)
	keys(.A)
	keys(.E)
	values(value, &other)
	others(1, 3, &Holder{})
	libraries(json.Integer(7), nil)
	defaults(.Red)
	fmt.println(point)
}
`

@(private = "file", rodata)
places := []string {
	"switch color {\n\tcase .Green",
	"switch shade {",
	"switch color {\n\tcase .Red:\n\t\tbreak",
	"switch key {",
	"switch v in value {",
	"switch &v in pointer {",
	"switch _ in small {",
	"switch v in result {",
	"switch holder.state {",
	"switch ODIN_OS {",
	"switch v in parsed {",
	"switch _ in failure {",
	"switch info in type_info_of(Point).variant {",
	"switch color {\n\tcase .Red:\n\t\tfmt",
}

@(test)
switches_filled_with_cases_compile_and_print_the_same :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	filled := PROGRAM
	client := testkit.start_indexed_server(t, PROGRAM, odin_root = ODIN_ROOT)
	defer testkit.stop_server(client)
	for place, i in places {
		marked, found := strings.replace(filled, strings.concatenate({"#partial ", place}), strings.concatenate({"#partial <|>", place}), 1)
		testing.expectf(t, found, "%q is not in the program", place)
		if i > 0 {
			testkit.change_document(client, "main.odin", filled)
		}
		filled = testkit.code_after_refactoring(client, FILL, marked)
		if filled == "" {
			testing.expectf(t, false, "nothing was filled at %q:\n%s", place, marked)
			return
		}
	}
	testing.expect(t, !strings.contains(filled, "#partial"), filled)
	testing.expect_value(t, output_of_program(t, filled), output_of_program(t, PROGRAM))
}

@(test)
switches_marked_partial_compile_again :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	code, _ := strings.replace_all(PROGRAM, "#partial ", "")
	for place in places {
		marked, found := strings.replace(code, place, strings.concatenate({"<|>", place}), 1)
		testing.expectf(t, found, "%q is not in the program", place)
		code = testkit.code_after_refactoring(t, PARTIAL, marked)
		if code == "" {
			testing.expectf(t, false, "nothing was added at %q:\n%s", place, marked)
			return
		}
	}
	testing.expect_value(t, code, PROGRAM)
}

@(test)
a_default_case_does_not_make_a_switch_complete_for_the_compiler :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("package main\n\nE :: enum { A, B }\nU :: union { int, f32 }\n\nmain :: proc() {\n\te: E\n\tswitch e {\n\tcase .A:\n\tcase:\n\t}\n\tu: U\n\tswitch _ in u {\n\tcase int:\n\tcase:\n\t}\n}\n")
	directory := testkit.create_directory(files)
	defer testkit.remove_directory(directory)
	state, _, errors, _ := os.process_exec({command = {"odin", "check", directory}}, context.allocator)
	testing.expect(t, !state.success, "the compiler takes a switch with a default as complete")
	testing.expectf(t, strings.count(string(errors), "Unhandled switch case") == 2, "%s", string(errors))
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
switch_actions_are_answered_at_every_stage_of_typing_a_switch :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	HEADER :: "package game\n\nColor :: enum { Red, Green }\nValue :: union { int, f32 }\n\nrun :: proc(color: Color, value: Value) {\n\t"
	FOOTER :: "\n}\n\nafter :: proc() {}\n"
	files, _ := testkit.parse_project(HEADER)
	client := testkit.start_in_process_server(t, files, testkit.default_options())
	defer testkit.disconnect(client)
	offered := 0
	for typed in ([]string{"#partial switch color { case .Red: case: }", "switch v in value { case int: x := v; case: }"}) {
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
					testing.expectf(t, is_resolved && resolved.edit != nil, "no edit for %q:\n%s", action.title, code)
				}
			}
		}
	}
	testing.expect(t, offered > 0, "the switches were never offered an action")
}
