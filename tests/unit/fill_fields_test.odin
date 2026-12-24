package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"

FILL :: "Fill missing struct fields"

@(test)
fill_fields_adds_the_fields_that_are_not_set :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Player :: struct { name: string, health, armor: int, alive: bool }
 
 spawn :: proc() {
-	player := Player{he<|>alth = 3}
+	player := Player{health = 3, name = "", armor = 0, alive = false}
 	_ = player
 }
`)
}

@(test)
fill_fields_gives_every_type_its_zero_value :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Id :: distinct int
 Name :: distinct string
 Color :: enum { Red, Green }
 Offset :: enum { Low = -1, Middle, High }
 Level :: enum { First = 1, Second }
 Shape :: union { int, f32 }
 Always :: union #no_nil { int, f32 }
 Point :: struct { x, y: int }
 Flags :: distinct bit_set[Color]
 
 All :: struct {
 	id: Id, ratio: f32, z: complex64, spin: quaternion128, letter: rune, address: uintptr,
 	ready: bool, wide: b32,
 	name: Name, label: cstring, utf: string16,
 	raw: rawptr, next: ^All, many: [^]int, items: []int, list: [dynamic]int, lookup: map[int]int,
 	call: proc(), anything: any, kind: typeid, shape: Shape, always: Always,
 	color: Color, offset: Offset, level: Level,
 	point: Point, grid: [3]int, flags: Flags, transform: matrix[2, 2]f32, by_color: [Color]int,
 }
 
 make_all :: proc() -> All {
-	return All{<|>}
+	return All{
+		id = 0,
+		ratio = 0,
+		z = 0,
+		spin = 0,
+		letter = 0,
+		address = 0,
+		ready = false,
+		wide = false,
+		name = "",
+		label = "",
+		utf = "",
+		raw = nil,
+		next = nil,
+		many = nil,
+		items = nil,
+		list = nil,
+		lookup = nil,
+		call = nil,
+		anything = nil,
+		kind = nil,
+		shape = nil,
+		always = {},
+		color = .Red,
+		offset = .Middle,
+		level = {},
+		point = {},
+		grid = {},
+		flags = {},
+		transform = {},
+		by_color = {},
+	}
 }
`)
}

@(test)
fill_fields_writes_braces_for_types_that_are_unknown :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Box :: struct($T: typeid) { item: T, other: Missing, count: int }
 
 make_box :: proc($T: typeid) -> Box(T) {
-	return Box(T){<|>}
+	return Box(T){
+		item = {},
+		other = {},
+		count = 0,
+	}
 }
`)
}

@(test)
fill_fields_does_not_use_a_name_that_means_something_else :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Node :: struct { done: bool, next: ^Node }
 
 make_node :: proc() {
 	false := 1
 	nil := 2
-	node := Node{<|>}
+	node := Node{
+		done = {},
+		next = {},
+	}
 	_, _, _ = node, false, nil
 }
`)
}

@(test)
fill_fields_keeps_a_literal_with_fields_on_one_line :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
-	p := Point{x = 1<|>}
+	p := Point{x = 1, y = 0, z = 0}
 	_ = p
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
-	p := Point{ y = 1, <|>}
+	p := Point{ y = 1, x = 0, z = 0, }
 	_ = p
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
-	p := Point{x = 1 /* one */<|> }
+	p := Point{x = 1, /* one */ y = 0, z = 0 }
 	_ = p
 }
`)
}

@(test)
fill_fields_adds_lines_to_a_literal_of_several_lines :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
 	p := Point{
-		y = 1,<|>
+		y = 1,
+		x = 0,
+		z = 0,
 	}
 	_ = p
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
 	p := Point{
-		y = 1<|>
+		y = 1,
+		x = 0,
+		z = 0,
 	}
 	_ = p
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
 	p := Point{
-		y = 1 // one<|>
+		y = 1, // one
+		x = 0,
+		z = 0,
 	}
 	_ = p
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
 	p := Point{
-		y = 1, // one<|>
+		y = 1, // one
+		x = 0,
+		z = 0,
 	}
 	_ = p
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
-	p := Point{<|>
+	p := Point{
+		x = 0,
+		y = 0,
+		z = 0,
 	}
 	_ = p
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
 	p := Point{
-		// none yet<|>
+		// none yet
+		x = 0,
+		y = 0,
+		z = 0,
 	}
 	_ = p
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
 	p := Point{
-		y = 1}<|>
+		y = 1,
+		x = 0,
+		z = 0}
 	_ = p
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
 	p := Point{
-		y = 1,<|>}
+		y = 1,
+		x = 0,
+		z = 0,}
 	_ = p
 }
`)
}

@(test)
fill_fields_breaks_up_an_empty_literal :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
-	p := Point{<|> }
+	p := Point{
+		x = 0,
+		y = 0,
+		z = 0,
+	}
 	_ = p
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
 run :: proc() {
-	p := Point{ /* none */<|> }
+	p := Point{ /* none */
+		x = 0,
+		y = 0,
+		z = 0,
+	}
 	_ = p
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y, z: int }
 
-ORIGIN := Point{<|>}
+ORIGIN := Point{
+	x = 0,
+	y = 0,
+	z = 0,
+}
`)
}

@(test)
fill_fields_writes_the_line_endings_and_indentation_of_the_file :: proc(t: ^testing.T) {
	spaces := testkit.code_after_refactoring(t, FILL, "package game\n\nPoint :: struct { x, y: int }\n\nrun :: proc() {\n    p := Point{<|>}\n}\n")
	testing.expect_value(t, spaces, "package game\n\nPoint :: struct { x, y: int }\n\nrun :: proc() {\n    p := Point{\n        x = 0,\n        y = 0,\n    }\n}\n")
	windows := testkit.code_after_refactoring(t, FILL, "package game\r\n\r\nPoint :: struct { x, y: int }\r\n\r\np := Point{\r\n\tx = 1<|>\r\n}\r\n")
	testing.expect_value(t, windows, "package game\r\n\r\nPoint :: struct { x, y: int }\r\n\r\np := Point{\r\n\tx = 1,\r\n\ty = 0,\r\n}\r\n")
}

@(test)
fill_fields_fills_a_using_field_as_a_whole :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Position :: struct { x, y: int }
 Entity :: struct { using position: Position, id: int }
 Player :: struct { using entity: Entity, lives: int }
 
 run :: proc() {
-	p := Player{lives = 3<|>}
+	p := Player{lives = 3, entity = {}}
 	_ = p
 }
`)
}

@(test)
fill_fields_fills_the_rest_of_a_using_field_that_is_partly_set :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Position :: struct { x, y: int }
 Entity :: struct { using position: Position, id: int }
 Player :: struct { using entity: Entity, lives: int }
 
 run :: proc() {
-	p := Player{x = 1<|>}
+	p := Player{x = 1, y = 0, id = 0, lives = 0}
 	_ = p
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Position :: struct { x, y: int }
 Entity :: struct { using position: Position, id: int }
 
 run :: proc() {
-	e := Entity{id = 1<|>}
+	e := Entity{id = 1, position = {}}
 	_ = e
 }
`)
}

@(test)
fill_fields_leaves_a_using_field_that_it_cannot_split :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Number :: struct #raw_union { whole: int, part: f32 }
 Mixed :: struct { using axes: [3]f32, using number: Number, id: int }
 
 run :: proc() {
-	m := Mixed{x = 1, whole = 2<|>}
+	m := Mixed{x = 1, whole = 2, id = 0}
 	_ = m
 }
`)
}

@(test)
fill_fields_works_on_every_kind_of_literal_with_fields :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y: int }
 Line :: struct { from, to: Point }
 
 run :: proc() {
-	l := Line{from = Point{x = 1<|>}}
+	l := Line{from = Point{x = 1, y = 0}}
 	_ = l
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y: int }
 
 run :: proc() {
-	points := []Point{{x = 1}, {<|>y = 2}}
+	points := []Point{{x = 1}, {y = 2, x = 0}}
 	_ = points
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Header :: bit_field u16 { length: int | 12, last: bool | 1 }
 
 run :: proc() {
-	h := Hea<|>der{}
+	h := Header{
+		length = 0,
+		last = false,
+	}
 	_ = h
 }
`)
	expect_refactoring(t, FILL, `
=== shapes/shapes.odin
 package shapes
 
 Kind :: enum { Round, Square }
 Shape :: struct { kind: Kind, size: f32 }
=== main.odin
 package game
 
 import "shapes"
 
 run :: proc() {
-	s := &shapes.Shape{<|>}
+	s := &shapes.Shape{
+		kind = .Round,
+		size = 0,
+	}
 	_ = s
 }
`)
}

@(test)
fill_fields_is_offered_where_a_value_or_key_is_unknown :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y: int }
 
 run :: proc() {
-	p := Point{x = missing<|>, z = 2}
+	p := Point{x = missing, z = 2, y = 0}
 }
`)
}

@(test)
fill_fields_is_not_offered_where_there_is_nothing_to_fill :: proc(t: ^testing.T) {
	HEADER :: "package game\n\nPoint :: struct { x, y: int }\nNumber :: struct #raw_union { whole: int, part: f32 }\nEmpty :: struct {}\n\n"
	for code in ([]string {
		"p := Point{x = 1, y = 2<|>}",
		"p := Point{1<|>}",
		"p := Point{1, 2<|>}",
		"p := Point{x = 1, 2<|>}",
		"n := Number{<|>}",
		"e := Empty{<|>}",
		"a := [2]int{<|>}",
		"m := map[string]int{<|>}",
		"u := Unknown{<|>}",
		"u := {<|>}",
		"p: Point<|>",
		"run :: proc() {\n\tp := Point{}\n\t_ = p<|>\n}",
		"Holder :: struct { call: proc(), count: int }\nh := Holder{call = proc() {\n\t<|>\n}}",
	}) {
		expect_no_code_action(t, FILL, strings.concatenate({HEADER, code, "\n"}, context.temp_allocator))
	}
}

@(test)
fill_fields_is_not_offered_in_a_broken_literal :: proc(t: ^testing.T) {
	HEADER :: "package game\n\nPoint :: struct { x, y: int }\n\n"
	for code in ([]string {
		"p := Point{<|>",
		"p := Point{x = 1<|>",
		"p := Point{x =<|>}",
		"p := Point{x<|>}",
		"p := Point{x = 1 y<|>}",
		"run :: proc() {\n\tp := Point{x = 1<|>\n}",
		"run :: proc() {\n\tp := Point{<|>\n\t_ = p\n}",
		"run :: proc() {\n\tp := Point{x = 1,<|>\n}\n\nother :: proc() {}",
		"run :: proc(b: bool) {\n\tswitch b {\n\tcase true:\n\t\tp := Point{<|>\n\t}\n}",
	}) {
		expect_no_code_action(t, FILL, strings.concatenate({HEADER, code, "\n"}, context.temp_allocator))
	}
}

@(test)
fill_fields_works_while_the_code_around_it_is_broken :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y: int }
 
 run :: proc() {
 	if 
-	p := Point{x = 1<|>}
+	p := Point{x = 1, y = 0}
 	other(
 }
`)
}

@(test)
fill_fields_gives_the_edit_at_once_to_an_editor_that_cannot_ask_later :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	options := testkit.default_options()
	options.eager_code_actions = true
	files, _ := testkit.parse_project("package game\n\nPoint :: struct { x, y: int }\n\np := Point{x = 1}\n")
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	expect_refactoring(client, FILL, `
 package game
 
 Point :: struct { x, y: int }
 
-p := Point{x = 1<|>}
+p := Point{x = 1, y = 0}
`)
}

@(test)
fill_fields_is_refused_for_a_file_that_changed_since_it_was_offered :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	CODE :: "package game\n\nPoint :: struct { x, y: int }\n\np := Point{}\n"
	files, _ := testkit.parse_project(CODE)
	client := testkit.start_in_process_server(t, files, testkit.default_options())
	defer testkit.disconnect(client)
	place := lsp.Position{4, 11}
	params := lsp.Code_Action_Params {
		text_document = {testkit.uri_in(client, "main.odin")},
		range         = {place, place},
	}
	params.ctx.only = {lsp.REFACTOR_REWRITE}
	actions, _ := testkit.request_result(client, "textDocument/codeAction", params, []lsp.Code_Action)
	if !testing.expect_value(t, len(actions), 1) {
		return
	}
	testkit.change_document(client, "main.odin", strings.concatenate({CODE, "\n"}))
	answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "codeAction/resolve", actions[0]))
	testing.expectf(t, strings.contains(answer.error, "changed"), "got %v", answer)
}

@(test)
fill_fields_breaks_up_a_literal_in_a_do_body_which_still_parses :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y: int }
 
 run :: proc(ready: bool) {
 	p: Point
-	if ready do p = Point{<|>}
+	if ready do p = Point{
+		x = 0,
+		y = 0,
+	}
 }
`)
}

@(test)
fill_fields_follows_a_struct_that_is_declared_below_the_literal :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 run :: proc() {
-	p := Player{<|>}
+	p := Player{
+		color = .Red,
+		health = 0,
+	}
 	_ = p
 }
 
 Color :: enum { Red, Green }
 Player :: struct { color: Color, health: int }
`)
}

@(test)
fill_fields_works_in_a_file_for_another_platform :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
=== main.odin
 #+build windows
 package game
 
 run :: proc() {
-	h := Handle{<|>}
+	h := Handle{
+		id = 0,
+	}
 	_ = h
 }
=== handle_windows.odin
 package game
 
 Handle :: struct { id: int }
`)
}

@(test)
fill_fields_is_offered_inside_a_switch :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y: int }
 
 run :: proc(ready: bool) {
 	switch ready {
 	case true:
-		p := Point{x = 1<|>}
+		p := Point{x = 1, y = 0}
 	}
 }
`)
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y: int }
 Value :: union { int, f32 }
 
 run :: proc(value: Value, ready: bool) -> Point {
 	switch v in value {
 	case int:
 		if ready {
-			return {x = v<|>}
+			return {x = v, y = 0}
 		}
 	case f32:
 	}
 	return {}
 }
`)
}

@(test)
fill_fields_leaves_out_any_where_the_value_must_be_constant :: proc(t: ^testing.T) {
	HEADER :: " package game\n \n Holder :: struct { a: any, n: int }\n Outer :: struct { inner: Holder }\n \n"
	for change in ([][2]string {
		{"-global := Holder{<|>}", "+global := Holder{\n+\tn = 0,\n+}"},
		{"-CONSTANT :: Holder{<|>}", "+CONSTANT :: Holder{\n+\tn = 0,\n+}"},
		{"-global := Outer{inner = {<|>}}", "+global := Outer{inner = {\n+\tn = 0,\n+}}"},
		{" when ODIN_DEBUG {\n-\tglobal := Holder{<|>}\n }", "+\tglobal := Holder{\n+\t\tn = 0,\n+\t}"},
		{" run :: proc() {\n \t@(static)\n-\tkept := Holder{<|>}\n }", "+\tkept := Holder{\n+\t\tn = 0,\n+\t}"},
		{" run :: proc() {\n \t@(thread_local)\n-\tkept := Holder{<|>}\n }", "+\tkept := Holder{\n+\t\tn = 0,\n+\t}"},
		{" run :: proc() {\n-\tLOCAL :: Holder{<|>}\n }", "+\tLOCAL :: Holder{\n+\t\tn = 0,\n+\t}"},
		{"-run :: proc(holder := Holder{<|>}) {}", "+run :: proc(holder := Holder{\n+\tn = 0,\n+}) {}"},
		{" run :: proc() {\n \tholder: Holder\n-\tholder = {<|>}\n }", "+\tholder = {\n+\t\ta = nil,\n+\t\tn = 0,\n+\t}"},
	}) {
		lines := strings.split_lines(change[0], context.temp_allocator)
		diff := strings.builder_make(context.temp_allocator)
		strings.write_string(&diff, "\n")
		strings.write_string(&diff, HEADER)
		for line in lines {
			strings.write_string(&diff, line)
			strings.write_string(&diff, "\n")
			if strings.has_prefix(line, "-") {
				strings.write_string(&diff, change[1])
				strings.write_string(&diff, "\n")
			}
		}
		expect_refactoring(t, FILL, strings.to_string(diff))
	}
	expect_no_code_action(t, FILL, "package game\n\nHolder :: struct { a: any, n: int }\n\nglobal := Holder{n = 1<|>}\n")
}

@(test)
fill_fields_writes_braces_for_an_enum_whose_zero_member_has_no_name :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Kind :: enum { _, Round }
 Shape :: struct { kind: Kind, size: int }
 
-shape := Shape{size = 1<|>}
+shape := Shape{size = 1, kind = {}}
`)
}

@(test)
fill_fields_is_refused_where_a_new_name_would_mean_another_field :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, FILL, "would mean something else", `
package game

Deep :: struct { v: int }
First :: struct { using deep: Deep }
Second :: struct { v, w: int }
Twice :: struct { using first: First, using second: Second }

run :: proc() {
	t := Twice{w = 1<|>}
}
`)
}

@(test)
fill_fields_takes_a_literal_with_any_line_break_as_one_of_several_lines :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Point :: struct { x, y: int }
 Line :: struct { from, to: Point, width: int }
 
 run :: proc() {
 	line := Line{from = {
 		x = 1,
 		y = 2,
-	}<|>}
+	},
+		to = {},
+		width = 0}
 }
`)
}

@(test)
fill_fields_takes_the_indentation_from_code_and_not_from_comments :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 /*
     A header.
 */
 package game
 
 Point :: struct { x, y: int }
 
-p := Point{<|>}
+p := Point{
+	x = 0,
+	y = 0,
+}
 
 run :: proc() {
 	q := 1
 }
`)
}

@(test)
fill_fields_is_offered_right_after_a_procedure_in_a_literal :: proc(t: ^testing.T) {
	expect_refactoring(t, FILL, `
 package game
 
 Button :: struct { press: proc(), size: int }
 
 run :: proc() {
 	button := Button{press = proc() {
-	}<|>}
+	},
+		size = 0}
 }
`)
}
