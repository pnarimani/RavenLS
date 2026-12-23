package unit_tests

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

Point :: struct { x: int }

main :: proc(us<|>ing _: Point) { print(x) }
`)
}
