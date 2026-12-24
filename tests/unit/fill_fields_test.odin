package unit_tests

import "../testkit"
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
