package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"

ENABLE :: "Enable 'using' statements in this file"
EXPLICIT :: "Replace 'using' with explicit names"

@(test)
quick_fix_enables_the_using_statement :: proc(t: ^testing.T) {
	expect_quick_fix(t, title = ENABLE, diff = `
+#+feature using-stmt
 package game
 
 Point :: struct { x, y: int }
 
 sum :: proc(point: Point) -> int {
 	us<|>ing point
 	return x + y
 }
`)
}

@(test)
quick_fix_enables_using_on_parameters :: proc(t: ^testing.T) {
	expect_quick_fix(t, title = ENABLE, diff = `
+#+feature using-stmt
 #+build linux, darwin
 package game
 
 Point :: struct { x, y: int }
 
 sum :: proc(using po<|>int: Point) -> int { return x + y }
`)
}

@(test)
quick_fix_adds_to_the_features_of_the_file :: proc(t: ^testing.T) {
	expect_quick_fix(t, title = ENABLE, diff = `
-#+feature dynamic-literals
+#+feature dynamic-literals using-stmt
 package game
 
 Point :: struct { x, y: int }
 
 sum :: proc(point: Point) -> int {
 	using po<|>int
 	return x + y
 }
`)
}

@(test)
quick_fix_is_not_offered_where_the_compiler_accepts_using :: proc(t: ^testing.T) {
	expect_no_code_action(t, ENABLE, `
#+feature using-stmt
package game

Point :: struct { x, y: int }

sum :: proc(point: Point) -> int {
	us<|>ing point
	return x + y
}
`)
	expect_no_code_action(t, ENABLE, `
package game

Point :: struct { x, y: int }

sum :: proc() -> int {
	us<|>ing point := Point{1, 2}
	return x + y
}
`)
	expect_no_code_action(t, ENABLE, `
package game

Point :: struct { x, y: int }
Circle :: struct { us<|>ing center: Point }
`)
	expect_no_code_action(t, ENABLE, `
package game

Point :: struct { x, y: int }

sum :: proc(point: Point) -> int {
	using point
	return x + <|>y
}
`)
}

@(test)
rewrite_replaces_a_using_statement :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 print :: proc(values: ..any) {}
 
 Point :: struct { x, y: int }
 
 sum :: proc(point: Point) -> int {
-	us<|>ing point
-	if y > 1 { print(&y, Point{x = y}) }
-	for y in 0..<x { print(y) }
-	{ x := x; print(x) }
-	return x + y
+	if point.y > 1 { print(&point.y, Point{x = point.y}) }
+	for y in 0..<point.x { print(y) }
+	{ x := point.x; print(x) }
+	return point.x + point.y
 }
`)
}

@(test)
rewrite_works_in_a_file_that_is_not_open :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, is_open = false, diff = `
 package game
 
 Point :: struct { x, y: int }
 
 sum :: proc(point: Point) -> int {
-	us<|>ing point
-	return x + y
+	return point.x + point.y
 }
`)
}

@(test)
rewrite_keeps_what_shares_the_line_with_using :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 Point :: struct { x, y: int }
 
-first :: proc(point: Point) -> int { us<|>ing point; return x }
+first :: proc(point: Point) -> int { return point.x }
`)
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 Point :: struct { x, y: int }
 
 first :: proc(point: Point) -> int {
-	us<|>ing point // for x
-	return x
+	// for x
+	return point.x
 }
`)
}

@(test)
rewrite_replaces_using_on_parameters_and_declarations :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 Point :: struct { x, y: int }
 
-sum :: proc(using po<|>int: ^Point, z: int) -> int { return x + y + z }
+sum :: proc(point: ^Point, z: int) -> int { return point.x + point.y + z }
`)
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 Point :: struct { x, y: int }
 
 sum :: proc() -> int {
-	us<|>ing point := Point{1, 2}
-	x += 1
-	return x + point.y
+	point := Point{1, 2}
+	point.x += 1
+	return point.x + point.y
 }
`)
}

@(test)
rewrite_replaces_using_of_enums_packages_and_fields :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 Direction :: enum { North, South }
 turn :: proc(to: Direction) {}
 
 main :: proc(facing: Direction) {
-	us<|>ing Direction
-	switch facing { case North: turn(South); case .South: }
-	costs := [Direction]int{North = 1, South = 2}
+	switch facing { case Direction.North: turn(Direction.South); case .South: }
+	costs := [Direction]int{Direction.North = 1, Direction.South = 2}
 }
`)
	expect_refactoring(t, title = EXPLICIT, diff = `
=== main.odin
 package game
 
 import "render"
 
 main :: proc() {
-	us<|>ing render
-	draw(1)
+	render.draw(1)
 }
=== render/draw.odin
 package render
 
 draw :: proc(depth: int) {}
`)
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 print :: proc(values: ..any) {}
 
 Point :: struct { x, y: int }
 Entity :: struct { using position: Point }
 Player :: struct { entity: Entity }
 
 main :: proc(player: ^Player) {
-	us<|>ing player.entity
-	print(x)
+	print(player.entity.x)
 }
`)
}

@(test)
rewrite_leaves_other_usings_alone :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 print :: proc(values: ..any) {}
 
 Point :: struct { x: int }
 Size :: struct { width: int }
 
 main :: proc(point: Point, size: Size) {
-	us<|>ing point
 	using size
-	print(x, width)
+	print(point.x, width)
 }
`)
}

@(test)
rewrite_is_refused_when_the_name_means_something_else :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, title = EXPLICIT, reason = "'point' means something else where 'x' is used", source = `
package game

print :: proc(values: ..any) {}

Point :: struct { x: int }

main :: proc(point: Point) {
	us<|>ing point
	{
		point := 1
		print(x)
	}
}
`)
	expect_refused_refactoring(t, title = EXPLICIT, reason = "has no name", source = `
package game

print :: proc(values: ..any) {}

Point :: struct { x: int }

main :: proc(us<|>ing _: Point) { print(x) }
`)
}

@(test)
rewrite_tells_keys_of_maps_from_names_of_fields :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 #+feature dynamic-literals
 package game
 
 print :: proc(values: ..any) {}
 
 k := "global"
 Point :: struct { x: int, k: string }
 
 main :: proc(p: Point) {
-	us<|>ing p
-	print(map[string]int{k = x}, Point{x = x, k = k}, [3]int{0 = x})
-	draw(x = x)
+	print(map[string]int{p.k = p.x}, Point{x = p.x, k = p.k}, [3]int{0 = p.x})
+	draw(x = p.x)
 }
 
 draw :: proc(x: int) {}
`)
}

@(test)
rewrite_names_the_receiver_of_an_arrow_call_once :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 Button :: struct { press: proc(button: ^Button, times: int) }
 Panel :: struct { button: Button, times: int }
 
 main :: proc(p: ^Panel) {
-	us<|>ing p
-	button->press(times)
+	p.button->press(p.times)
 }
`)
}

@(test)
rewrite_names_the_subject_of_a_type_switch :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 print :: proc(values: ..any) {}
 
 Value :: union { int, string }
 Holder :: struct { u: Value }
 
 main :: proc(p: Holder) {
-	us<|>ing p
-	switch u in u { case int: print(u); case string: }
+	switch u in p.u { case int: print(u); case string: }
 }
`)
}

@(test)
rewrite_reaches_into_nested_procedures_for_a_global :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 Point :: struct { x: int }
 origin: Point
 
 main :: proc() {
-	us<|>ing origin
-	inner :: proc() -> int { return x }
+	inner :: proc() -> int { return origin.x }
 }
`)
}

@(test)
rewrite_leaves_the_name_of_a_field_in_offset_of_alone :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 print :: proc(values: ..any) {}
 
 Point :: struct { x: int }
 
 main :: proc(p: Point) {
-	us<|>ing p
-	print(offset_of(Point, x), size_of(x))
+	print(offset_of(Point, x), size_of(p.x))
 }
`)
}

@(test)
rewrite_changes_code_for_other_platforms :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 print :: proc(values: ..any) {}
 
 Point :: struct { x, y: int }
 
 main :: proc(p: Point) {
-	us<|>ing p
 	when ODIN_OS == .Freestanding {
 		x := 1
-		print(x, y)
+		print(x, p.y)
 	}
 }
`)
}

@(test)
rewrite_is_refused_when_the_names_behind_using_are_unknown :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, title = EXPLICIT, reason = "which names 'p' brings", source = `
package game

first :: proc(p: ^$T) -> int { us<|>ing p; return x }
`)
	expect_refused_refactoring(t, title = EXPLICIT, reason = "which names 'p' brings", source = `
package game

first :: proc() -> int { p := missing(); us<|>ing p; return x }
`)
	expect_refused_refactoring(t, title = EXPLICIT, reason = "which names 'p' brings", source = `
package game

Holder :: struct($T: typeid) { using inner: T }

first :: proc(us<|>ing p: ^Holder($T)) -> int { return x }
`)
}

@(test)
rewrite_is_refused_when_a_name_is_unknown :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, title = EXPLICIT, reason = "'missing' is not declared", source = `
package game

Point :: struct { x: int }

main :: proc(p: Point) {
	us<|>ing p
	print(x, missing)
}

print :: proc(values: ..int) {}
`)
}

@(test)
rewrite_is_refused_when_the_code_asks_whether_a_name_exists :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, title = EXPLICIT, reason = "'#defined(x)'", source = `
package game

Point :: struct { x: int }

main :: proc(p: Point) {
	us<|>ing p
	print(#defined(x))
}

print :: proc(values: ..bool) {}
`)
}

@(test)
rewrite_is_refused_when_only_using_follows_do :: proc(t: ^testing.T) {
	expect_refused_refactoring(t, title = EXPLICIT, reason = "nothing would be left", source = `
package game

Point :: struct { x: int }

main :: proc(p: Point) { if p.x > 0 do us<|>ing p }
`)
}

@(test)
rewrite_removes_the_whole_line_in_a_file_with_windows_line_ends :: proc(t: ^testing.T) {
	source := "package game\r\n\r\nPoint :: struct { x: int }\r\n\r\nfirst :: proc(p: Point) -> int {\r\n\tus<|>ing p\r\n\treturn x\r\n}\r\n"
	expected := "package game\r\n\r\nPoint :: struct { x: int }\r\n\r\nfirst :: proc(p: Point) -> int {\r\n\treturn p.x\r\n}\r\n"
	testing.expect_value(t, testkit.code_after_refactoring(t, EXPLICIT, source), expected)
}

@(test)
quick_fix_keeps_the_mark_and_the_line_ends_of_windows_files :: proc(t: ^testing.T) {
	code := "package game\r\n\r\nPoint :: struct { x: int }\r\n\r\nfirst :: proc(p: Point) -> int { us<|>ing p; return x }\r\n"
	result := testkit.code_after_code_action(t, lsp.QUICK_FIX, ENABLE, testkit.join_source("\ufeff", code, ""))
	testing.expectf(t, strings.has_prefix(result, "\ufeff#+feature using-stmt\r\npackage game\r\n"), "%q", result)
}

@(test)
rewrite_follows_a_path_through_a_pointer :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 Point :: struct { x: int }
 Player :: struct { place: Point }
 
 main :: proc(p: ^Player) -> int {
-	us<|>ing p^.place
-	return x
+	return p^.place.x
 }
`)
}

@(test)
rewrite_leaves_nested_procedures_that_see_a_global_alone :: proc(t: ^testing.T) {
	expect_refactoring(t, title = EXPLICIT, diff = `
 package game
 
 x := 1
 Point :: struct { x: int }
 
 main :: proc(p: Point) -> int {
-	us<|>ing p
 	inner :: proc() -> int { return x }
-	return x + inner()
+	return p.x + inner()
 }
`)
}
