package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:slice"
import "core:strings"
import "core:testing"

FILL_CASES :: "Fill missing switch cases"
ADD_PARTIAL :: "Add #partial to switch"

@(private = "file")
HEADER :: `package game

Color :: enum { Red, Green, Blue }
Value :: union { int, f32 }
`

@(test)
switch_cases_adds_the_enum_members_that_have_no_case :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green, Blue }

 run :: proc(color: Color) {
 	swi<|>tch color {
 	case .Green:
 		run(color)
+	case .Red:
+	case .Blue:
 	}
 }
`)
}

@(test)
switch_cases_adds_the_union_variants_that_have_no_case :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
 package game

 Point :: struct { x, y: int }
 Value :: union { int, f32, Point, ^Point, []Point, [2]int, map[int]f32 }

 run :: proc(value: Value) {
 	switch v in va<|>lue {
 	case f32:
 		_ = v
+	case int:
+	case Point:
+	case ^Point:
+	case []Point:
+	case [2]int:
+	case map[int]f32:
 	}
 }
`)
}

@(test)
switch_cases_fills_every_way_of_writing_the_subject :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
 package game

 Value :: union { int, f32 }

 run :: proc(value: ^Value) {
 	switch &v in value {<|>
+	case int:
+	case f32:
 	}
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game

 Value :: union { int, f32 }

 next :: proc() -> Value { return 1 }

 run :: proc() {
 	switch _ in next() {<|>
+	case int:
+	case f32:
 	}
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game

 Id :: distinct int
 Color :: enum { Red, Green }
 Shade :: distinct Color

 next :: proc() -> Shade { return .Red }

 run :: proc() {
 	switch shade := next(); shade {<|>
+	case .Red:
+	case .Green:
 	}
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game

 Player :: struct { state: enum { Idle, Walking } }

 run :: proc(player: ^Player) {
 	switch player.state {<|>
+	case .Idle:
+	case .Walking:
 	}
 }
`)
}

@(test)
switch_cases_counts_cases_by_what_they_are_worth :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
 package game

 Key :: enum { A, B, C, D, E, F, G, Last = G, _, H }
 FIRST :: Key.A

 run :: proc(key: Key) {
 	switch key {<|>
 	case FIRST, Key.B:
 	case .C ..< .E:
 	case .F ..= .F:
 	case .Last:
+	case .E:
+	case .H:
 	}
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game

 Level :: enum { Low = -1, Middle, High = 10, Top = High, Peak }

 run :: proc(level: Level) {
 	switch level {<|>
+	case .Low:
+	case .Middle:
+	case .High:
+	case .Peak:
 	}
 }
`)
}

@(test)
switch_cases_names_variants_of_other_packages :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
=== main.odin
 package game

 import s "shapes"

 run :: proc(shape: s.Shape) {
 	switch v in shape {<|>
+	case s.Circle:
+	case s.Square:
 	}
 }
=== shapes/shapes.odin
 package shapes

 Circle :: struct { radius: f32 }
 Square :: struct { side: f32 }
 Shape :: union { Circle, Square }
`)
}

@(test)
switch_cases_imports_the_package_of_a_variant :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
=== main.odin
 package game

 import "scene"
+import "shapes"

 run :: proc(node: scene.Node) {
 	switch v in node {<|>
+	case shapes.Circle:
+	case int:
 	}
 }
=== shapes/shapes.odin
 package shapes

 Circle :: struct { radius: f32 }
=== scene/scene.odin
 package scene

 import "../shapes"

 Node :: union { shapes.Circle, int }
`, is_indexed = true)
}

@(test)
switch_cases_writes_the_variants_of_a_generic_union :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
 package game

 Result :: union($T: typeid) { T, string }

 run :: proc(result: Result(int)) {
 	switch v in result {<|>
+	case int:
+	case string:
 	}
 }
`)
}

@(test)
switch_cases_recognises_the_cases_of_every_kind_of_variant :: proc(t: ^testing.T) {
	DECLARATIONS :: "package game\n\nBox :: struct($T: typeid) { item: T }\nId :: distinct int\nValue :: union { Box(int), Box(f32), ^int, [^]int, []Id, [2]int, [dynamic]int, map[Id]f32, proc(x: int) -> bool, bit_set[0..<8], matrix[2, 2]f32 }\n\nrun :: proc(value: Value) {\n\tswitch v in value {<|>\n\t"
	HANDLED :: "case Box(int), Box(f32), ^int, [^]int, []Id, [2]int, [dynamic]int:\n\tcase map[Id]f32, proc(x: int) -> bool, bit_set[0..<8], matrix[2, 2]f32:\n\t}\n}\n"
	expect_no_code_action(t, FILL_CASES, DECLARATIONS + HANDLED)
	expect_refactoring(t, FILL_CASES, `
 package game
 
 Box :: struct($T: typeid) { item: T }
 Value :: union { Box(int), Box(f32), int }
 
 run :: proc(value: Value) {
 	switch v in value {<|>
 	case Box(f32):
+	case Box(int):
+	case int:
 	}
 }
`)
}

@(test)
switch_cases_recognises_the_cases_of_an_imported_enum :: proc(t: ^testing.T) {
	DIFF :: `
=== main.odin
 package game
 
 import s "shapes"
 
 run :: proc(kind: s.Kind) {
 	switch kind {<|>
 	case .Circle, s.Kind.Square:
 	case s.DEFAULT:
+	case .Line:
 	}
 }
=== shapes/shapes.odin
 package shapes
 
 Kind :: enum { Circle, Square, Point, Line }
 DEFAULT :: Kind.Point
`
	expect_refactoring(t, FILL_CASES, DIFF)
	expect_refactoring(t, FILL_CASES, DIFF, is_indexed = true)
}

@(test)
switch_cases_places_new_cases_above_the_default :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green, Blue }

 run :: proc(color: Color) {
 	switch color {<|>
 	case .Red:
 		run(color) // again
+	case .Green:
+	case .Blue:

 	// everything else
 	case:
 		run(color)
 	}
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green }

 run :: proc(color: Color) {
 	switch color {<|>
+	case .Green:
 	case:
 	case .Red:
 	}
 }
`)
}

@(test)
switch_cases_leaves_a_case_that_falls_through_as_it_is :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green, Blue }

 run :: proc(color: Color) {
 	switch color {<|>
 	case .Red:
 		fallthrough
 	case:
 		run(color)
+	case .Green:
+	case .Blue:
 	}
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green }

 run :: proc(color: Color) {
 	switch color {<|>
 	case .Red:
 		when ODIN_DEBUG {
 			fallthrough
 		}
 	case:
+	case .Green:
 	}
 }
`)
}

@(test)
switch_cases_removes_partial_after_filling :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green }

 run :: proc(color: Color) {
-	#partial switch color {<|>
+	switch color {
 	case .Red:
+	case .Green:
 	}
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green }

 run :: proc(color: Color) {
-	loop: #partial switch color {<|>
+	loop: switch color {
 	case .Red:
 		break loop
+	case .Green:
 	}
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game
 
 Color :: enum { Red, Green }
 
 run :: proc(color: Color) {
-	#partial other: switch color {<|>
+	other: switch color {
 	case .Red:
 		break other
+	case .Green:
 	}
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game
 
 Color :: enum { Red, Green }
 
 run :: proc(color: Color) {
-	#par<|>tial switch color {
+	switch color {
 	case .Red:
+	case .Green:
 	}
 }
`)
}

@(test)
switch_cases_lays_cases_out_like_the_switch :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green }

 run :: proc(color: Color) {
-	switch color {<|>}
+	switch color {
+	case .Red:
+	case .Green:
+	}
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green }

 run :: proc(color: Color) {
-	switch color { case .Red:<|> }
+	switch color { case .Red:
+	case .Green:
+	}
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green, Blue }

 run :: proc(color: Color) {
-	switch color { case .Red:<|> case: }
+	switch color { case .Red:
+	case .Green:
+	case .Blue:
+	case: }
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green }

 run :: proc(color: Color) {
 	switch color {<|>
 		case .Red:
+		case .Green:
 	}
 }
`)
}

@(test)
switch_cases_writes_the_line_endings_and_indentation_of_the_file :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	spaces := testkit.code_after_refactoring(t, FILL_CASES, "package game\n\nColor :: enum { Red, Green }\n\nrun :: proc(color: Color) {\n    switch color {<|>\n    }\n}\n")
	testing.expect_value(t, spaces, "package game\n\nColor :: enum { Red, Green }\n\nrun :: proc(color: Color) {\n    switch color {\n    case .Red:\n    case .Green:\n    }\n}\n")
	windows := testkit.code_after_refactoring(t, FILL_CASES, "package game\r\n\r\nColor :: enum { Red, Green }\r\n\r\nrun :: proc(color: Color) {\r\n\tswitch color {<|>\r\n\t}\r\n}\r\n")
	testing.expect_value(t, windows, "package game\r\n\r\nColor :: enum { Red, Green }\r\n\r\nrun :: proc(color: Color) {\r\n\tswitch color {\r\n\tcase .Red:\r\n\tcase .Green:\r\n\t}\r\n}\r\n")
}

@(test)
switch_cases_fills_the_innermost_switch :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green }

 run :: proc(color: Color) {
 	switch color {
 	case .Red:
 		switch color {<|>
+		case .Red:
+		case .Green:
 		}
 	}
 }
`)
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green }

 run :: proc(color: Color) {
 	switch color {
 	case .Red:
 		switch color {
 		case .Red:
 		}
+	case .Green:
 	<|>
 	}
 }
`)
}

@(test)
switch_cases_adds_partial_to_an_incomplete_switch :: proc(t: ^testing.T) {
	expect_refactoring(t, ADD_PARTIAL, `
 package game

 Color :: enum { Red, Green }

 run :: proc(color: Color) {
-	switch color {<|>
+	#partial switch color {
 	case .Red:
 	case:
 	}
 }
`)
	expect_refactoring(t, ADD_PARTIAL, `
 package game

 Value :: union { int, f32 }

 run :: proc(value: Value) {
-	loop: switch v in value {<|>
+	loop: #partial switch v in value {
 	case int:
 		break loop
 	}
 }
`)
}

@(test)
switch_cases_lists_filling_before_partial :: proc(t: ^testing.T) {
	expect_switch_actions(t, strings.concatenate({HEADER, "run :: proc(color: Color) {\n\tswitch color {<|>\n\t}\n}\n"}, context.temp_allocator), {FILL_CASES, ADD_PARTIAL})
	expect_switch_actions(t, strings.concatenate({HEADER, "run :: proc(color: Color) {\n\t#partial switch color {<|>\n\t}\n}\n"}, context.temp_allocator), {FILL_CASES})
}

@(test)
switch_cases_is_offered_on_every_part_of_the_switch_itself :: proc(t: ^testing.T) {
	for code in ([]string {
		"\t<|>switch color {\n\tcase .Red:\n\t}",
		"\tswitch <|>color {\n\tcase .Red:\n\t}",
		"\tswitch color {\n\tca<|>se .Red:\n\t}",
		"\tswitch color {\n\tcase .R<|>ed:\n\t}",
		"\tswitch color {\n\tcase .Red:\n\t\t<|>\n\t}",
		"\tswitch color {\n\tcase .Red:\n\t<|>}",
		"\tswitch color {\n\tcase .Red:\n\t}<|>",
	}) {
		expect_switch_actions(t, strings.concatenate({HEADER, "run :: proc(color: Color) {\n", code, "\n}\n"}, context.temp_allocator), {FILL_CASES, ADD_PARTIAL})
	}
}

@(test)
switch_cases_is_not_offered_where_nothing_is_missing_or_known :: proc(t: ^testing.T) {
	for code in ([]string {
		"run :: proc(color: Color) {\n\tswitch color {<|>\n\tcase .Red, .Green, .Blue:\n\t}\n}",
		"run :: proc(color: Color) {\n\t#partial switch color {<|>\n\tcase .Red, .Green, .Blue:\n\t}\n}",
		"run :: proc(value: Value) {\n\tswitch v in value {<|>\n\tcase int, f32:\n\tcase nil:\n\t}\n}",
		"run :: proc(color: Color) {\n\tswitch color {\n\tcase .Red:\n\t\trun(<|>color)\n\t}\n}",
		"run :: proc(color: Color) {\n\tswitch color {\n\tcase .Red:\n\t\tif true {\n\t\t\t<|>\n\t\t}\n\t}\n}",
		"run :: proc(number: int) {\n\tswitch number {<|>\n\tcase 1:\n\t}\n}",
		"run :: proc(anything: any) {\n\tswitch v in anything {<|>\n\tcase int:\n\t}\n}",
		"run :: proc(number: int) {\n\tswitch {<|>\n\tcase number > 1:\n\t}\n}",
		"run :: proc(color: Unknown) {\n\tswitch color {<|>\n\t}\n}",
		"run :: proc(color: Color) {\n\tswitch color {<|>\n\tcase .Purple:\n\t}\n}",
		"run :: proc(color, other: Color) {\n\tswitch color {<|>\n\tcase other:\n\t}\n}",
		"Other :: enum { A, B }\n\nrun :: proc(color: Color) {\n\tswitch color {<|>\n\tcase Other.B:\n\t}\n}",
		"run :: proc(value: Value) {\n\tswitch v in value {<|>\n\tcase bool:\n\t}\n}",
		"run :: proc(value: Value) {\n\tswitch v in value {<|>\n\tcase Unknown:\n\t}\n}",
		"Broken :: union { int, Unknown }\n\nrun :: proc(value: Broken) {\n\tswitch v in value {<|>\n\t}\n}",
		"Broken :: enum { A = UNKNOWN, B }\n\nrun :: proc(value: Broken) {\n\tswitch value {<|>\n\t}\n}",
		"Empty :: enum {}\n\nrun :: proc(value: Empty) {\n\tswitch value {<|>\n\t}\n}",
	}) {
		source := strings.concatenate({HEADER, "\n", code, "\n"}, context.temp_allocator)
		expect_no_code_action(t, FILL_CASES, source)
		expect_no_code_action(t, ADD_PARTIAL, source)
	}
}

@(test)
switch_cases_is_not_offered_in_a_broken_switch :: proc(t: ^testing.T) {
	for code in ([]string {
		"run :: proc(color: Color) {\n\tswitch color {<|>\n",
		"run :: proc(color: Color) {\n\tswitch color {<|>\n}",
		"run :: proc(color: Color) {\n\tswitch color {<|>\n\tcase .\n\t}\n}",
		"run :: proc(color: Color) {\n\tswitch color {<|>\n\tcase .Red\n\t}\n}",
		"run :: proc(color: Color) {\n\tswitch color {<|>\n\tcase .Red:\n\t\tx := \n\t}\n}",
		"run :: proc(color: Color) {\n\tswitch color<|>\n}",
	}) {
		source := strings.concatenate({HEADER, "\n", code, "\n\nafter :: proc() {}\n"}, context.temp_allocator)
		expect_no_code_action(t, FILL_CASES, source)
		expect_no_code_action(t, ADD_PARTIAL, source)
	}
}

@(test)
switch_cases_works_while_the_code_around_it_is_broken :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL_CASES, `
 package game

 Color :: enum { Red, Green }

 run :: proc(color: Color) {
 	switch color {<|>
+	case .Red:
+	case .Green:
 	}
 	if
 }
`)
}

@(test)
switch_cases_is_refused_for_a_variant_that_cannot_be_named :: proc(t: ^testing.T) {
	PRIVATE :: `
=== main.odin
package game

import "scene"

run :: proc(node: scene.Node) {
	switch v in node {<|>
	}
}
=== scene/scene.odin
package scene

@(private)
Hidden :: struct {}

Node :: union { Hidden, int }
`
	expect_refused_refactoring(t, FILL_CASES, "private", PRIVATE)
	expect_refused_refactoring(t, FILL_CASES, "has no name", "package game\n\nValue :: union { struct { x: int }, int }\n\nrun :: proc(value: Value) {\n\tswitch v in value {<|>\n\t}\n}\n")
}

@(test)
switch_cases_still_offers_partial_when_a_variant_cannot_be_named :: proc(t: ^testing.T) {
	code := "package game\n\nValue :: union { struct { x: int }, int }\n\nrun :: proc(value: Value) {\n\tswitch v in value {<|>\n\t}\n}\n"
	expect_switch_actions(t, code, {FILL_CASES, ADD_PARTIAL})
	expect_refactoring(t, ADD_PARTIAL, `
 package game

 Value :: union { struct { x: int }, int }

 run :: proc(value: Value) {
-	switch v in value {<|>
+	#partial switch v in value {
 	}
 }
`)
}

@(test)
switch_cases_gives_the_edits_at_once_to_an_editor_that_cannot_ask_later :: proc(t: ^testing.T) {
	options := testkit.default_options()
	options.eager_code_actions = true
	files, _ := testkit.parse_project("package game\n\nColor :: enum { Red, Green }\n\nrun :: proc(color: Color) {\n\tswitch color {\n\t}\n}\n")
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	expect_refactoring(client, FILL_CASES, `
 package game
 
 Color :: enum { Red, Green }
 
 run :: proc(color: Color) {
 	switch color {<|>
+	case .Red:
+	case .Green:
 	}
 }
`)
	expect_refactoring(client, ADD_PARTIAL, `
 package game
 
 Color :: enum { Red, Green }
 
 run :: proc(color: Color) {
-	switch color {<|>
+	#partial switch color {
 	}
 }
`)
}

@(test)
switch_cases_is_refused_for_a_file_that_changed_since_it_was_offered :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	CODE :: "package game\n\nColor :: enum { Red, Green }\n\nrun :: proc(color: Color) {\n\tswitch color {\n\t}\n}\n"
	files, _ := testkit.parse_project(CODE)
	client := testkit.start_in_process_server(t, files, testkit.default_options())
	defer testkit.disconnect(client)
	actions := request_switch_actions(client, {5, 2})
	if !testing.expect_value(t, len(actions), 2) {
		return
	}
	testkit.change_document(client, "main.odin", strings.concatenate({CODE, "\n"}))
	for action in actions {
		answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "codeAction/resolve", action))
		testing.expectf(t, strings.contains(answer.error, "the file changed"), "%q is not refused: %s", action.title, answer.error)
	}
}

@(private = "file")
expect_switch_actions :: proc(t: ^testing.T, code: string, expected: []string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	cursor := strings.index(code, "<|>")
	source, _ := strings.remove(code, "<|>", 1)
	files, _ := testkit.parse_project(source)
	client := testkit.start_in_process_server(t, files, testkit.default_options())
	defer testkit.disconnect(client)
	line := strings.count(source[:cursor], "\n")
	column := cursor - (strings.last_index_byte(source[:cursor], '\n') + 1)
	titles := make([dynamic]string)
	for action in request_switch_actions(client, {u32(line), u32(column)}) {
		if action.title == FILL_CASES || action.title == ADD_PARTIAL {
			append(&titles, action.title)
		}
	}
	testing.expectf(t, slice.equal(titles[:], expected), "expected %v, got %v in:\n%s", expected, titles[:], code, loc = loc)
}

@(private = "file")
request_switch_actions :: proc(client: ^testkit.Client, place: lsp.Position) -> []lsp.Code_Action {
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, "main.odin")},
		range         = {place, place},
	}
	params.ctx.only = {lsp.REFACTOR_REWRITE}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	return actions
}
