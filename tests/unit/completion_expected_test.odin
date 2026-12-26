package unit_tests

import "../testkit"
import "core:testing"

@(private = "file")
TYPES :: `
package game

Direction :: enum { North, South, East }
Directions :: bit_set[Direction]
Color :: enum { Red }
Entity :: struct { health: int, facing: Direction, allowed: Directions, name: string }
Shape :: union { Circle, Square }
Circle :: struct { radius: f32 }
Square :: struct { side: f32 }

turn :: proc(direction: Direction, amount: int, force := false) {}
paint :: proc(color: Color) {}
paint_all :: proc(color: Color, count: int) {}
painting :: proc{paint, paint_all}

zone := 1

main :: proc(entity: ^Entity, direction: Direction, shape: Shape, allowed: Directions, costs: [Direction]int) -> Direction {
	`

@(private = "file")
with_types :: proc(code: string) -> string {
	return testkit.join_source(TYPES, code, "\n}\n")
}

@(test)
enum_values_follow_a_lone_dot :: proc(t: ^testing.T) {
	for code in ([]string{
		"facing: Direction = .<|>",
		"facing: Direction = .No<|>",
		"entity.facing = .<|>",
		"turn(.<|>",
		"turn(.<|>)",
		"turn(.<|>, 1)",
		"turn(amount = 1, direction = .<|>",
		"x := Entity{facing = .<|>",
		"x := Entity{\n\t\tfacing = .<|>,\n\t}",
		"x := Entity{1, .<|>}",
		"if direction == .<|>",
		"if direction == .<|> {\n\t}",
		"if direction != .No<|> {\n\t}",
		"for direction != .<|>",
		"if .<|> in allowed",
		"if .<|> in allowed {\n\t}",
		"if .<|> not_in entity.allowed {\n\t}",
		"allowed = {.<|>",
		"allowed = {.<|>}",
		"allowed += {.South, .<|>}",
		"x := Directions{.<|>",
		"x := allowed & {.<|>}",
		"entity.allowed -= {.<|>",
		"return .<|>",
		"x := costs[.<|>",
		"costs[.<|>] = 1",
		"x := [Direction]int{.<|>",
		"x := [Direction]int{.South = 1, .<|>",
		"x := [2]Direction{.<|>",
		"x := direction == .<|> ? 1 : 2",
		"x := Direction(.<|>",
		"switch direction {\n\tcase .<|>\n\t}",
		"switch direction {\n\tcase .<|>:\n\t}",
		"switch direction {\n\tcase .South, .<|>:\n\t}",
		"#partial switch direction {\n\tcase .<|>",
		"direction := direction if true else .<|>",
		"facing: Direction; facing = .<|>",
	}) {
		expect_completions(t, with_types(code), {"North"}, {"turn", "Red", "health"})
	}
	expect_completions(t, with_types("painting(.<|>"), {"Red"})
	expect_no_completions(t, with_types("x := .<|>"))
}

@(test)
values_of_an_expected_enum_come_first_without_a_dot :: proc(t: ^testing.T) {
	expect_first_completions(t, with_types("entity.facing = <|>"), {"direction", ".North", ".South", ".East"})
	expect_first_completions(t, with_types("entity.facing = No<|>"), {".North"})
	expect_first_completions(t, with_types("turn(<|>"), {"direction", ".North", ".South", ".East"})
	expect_first_completions(t, with_types("x := Directions{<|>"), {"direction", ".North", ".South", ".East"})
	expect_completion_edit(t, "North", `
 package game
 
 Direction :: enum { North }
 
 main :: proc() {
-	costs := [Direction]int{.no<|>}
+	costs := [Direction]int{.North = }
 }
`)
	expect_completion_edit(t, ".North", `
 package game
 
 Direction :: enum { North }
 
 main :: proc() {
-	facing: Direction = no<|>
+	facing: Direction = .North
 }
`)
}

@(test)
cases_offer_what_is_not_handled_yet :: proc(t: ^testing.T) {
	expect_first_completions(t, with_types("switch direction {\n\tcase .North:\n\tcase <|>\n\t}"), {".South", ".East"})
	expect_completions(t, with_types("switch direction {\n\tcase .North:\n\tcase .<|>\n\tcase .East:\n\t}"), {"South"}, {"North", "East"})
	expect_completions(t, with_types("switch direction {\n\tcase .North, .<|>:\n\t}"), {"South", "East"}, {"North"})
	expect_first_completions(t, with_types("switch value in shape {\n\tcase <|>\n\t}"), {"Circle", "Square"})
	expect_first_completions(t, with_types("switch value in shape {\n\tcase Circle:\n\tcase <|>\n\t}"), {"Square"})
	expect_completions(t, with_types("switch value in shape {\n\tcase Circle:\n\tcase <|>\n\t}"), {"Square"}, {"Circle"})
}

@(test)
cases_of_a_type_switch_can_name_a_package :: proc(t: ^testing.T) {
	expect_completions(t, `
=== main.odin
package game

import "shapes"

main :: proc(shape: shapes.Shape) {
	switch value in shape {
	case shapes.Circle:
	case sha<|>
	}
}
=== shapes/shapes.odin
package shapes

Shape :: union { Circle, Square }
Circle :: struct {}
Square :: struct {}
`, {"shapes", "shapes.Square"}, {"shapes.Circle", "shape"})
}

@(test)
literals_offer_the_fields_that_are_not_set :: proc(t: ^testing.T) {
	for code in ([]string{
		"x := Entity{na<|>}",
		"x := Entity{health = 1, <|>",
		"x := Entity{health = 1, na<|>}",
		"x := Entity{\n\t\thealth = 1,\n\t\t<|>\n\t}",
		"x := Entity{\n\t\t<|>\n\t\thealth = 1,\n\t}",
		"x := []Entity{{<|>",
		"x: Entity = {<|>",
		"entity^ = {<|>}",
		"x := &Entity{<|>}",
		"x := new_clone(Entity{<|>",
	}) {
		expect_completions(t, with_types(code), {"name"}, {"side"})
	}
	for code in ([]string{"x := Entity{<|>", "x := Entity{<|>}", "x := Entity{\n\t\t<|>\n\t}", "x := []Entity{{<|>", "x: Entity = {<|>"}) {
		expect_first_completions(t, with_types(code), {"health", "facing", "allowed", "name"})
	}
	expect_completions(t, with_types("x := Entity{health = 1, <|>}"), {"name", "facing"}, {"health"})
	expect_completions(t, with_types("x := Entity{1, <|>}"), {"direction"}, {"name"})
}

@(test)
arguments_can_be_named :: proc(t: ^testing.T) {
	expect_completions(t, with_types("turn(<|>"), {"direction =", "amount =", "force ="})
	expect_completions(t, with_types("turn(.North, <|>)"), {"amount =", "force ="}, {"direction ="})
	expect_completions(t, with_types("turn(amount = 1, <|>)"), {"direction =", "force ="}, {"amount ="})
	expect_completions(t, with_types("turn(am<|>)"), {"amount ="}, {"direction ="})
	expect_completions(t, with_types("painting(<|>)"), {"color =", "count ="})
	expect_completions(t, with_types("painting(.Red, <|>)"), {"count ="}, {"color ="})
	expect_completions(t, with_types("x := 1 + (<|>)"), {"zone"}, {"direction ="})
	expect_completion_edit(t, "amount =", `
 package game
 
 heal :: proc(amount: int) {}
 
 main :: proc() {
-	heal(am<|>)
+	heal(amount = )
 }
`)
	expect_completion_edit(t, "amount =", `
 package game
 
 heal :: proc(amount: int) {}
 
 main :: proc() {
-	heal(am<|> = 3)
+	heal(amount = 3)
 }
`)
}

@(test)
what_fits_the_type_comes_first :: proc(t: ^testing.T) {
	expect_first_completions(t, `
package game

health_text :: proc() -> string { return "" }
health_limit :: proc() -> int { return 1 }

heal :: proc(healer: string, health: int) {
	amount: int = he<|>
}
`, {"health", "health_limit", "healer", "heal", "health_text"})
	expect_first_completions(t, `
package game

Player :: struct { name: string, nation: int, near: ^Player }

main :: proc(player: Player) {
	other: ^Player = player.<|>
}
`, {"near", "name", "nation"})
	expect_first_completions(t, `
package game

main :: proc() {
	length := 1
	len<|>
}
`, {"len", "length"})
	expect_first_completions(t, `
package game

health := 1

main :: proc() {
	hp := 1
	h<|>
}
`, {"hp", "health"})
}

@(test)
calls_with_an_arrow_pass_the_receiver_themselves :: proc(t: ^testing.T) {
	code := "package game\n\nEdge :: enum { Left, Right }\nWindow :: struct { move: proc(window: ^Window, edge: Edge, distance: int) }\n\nmain :: proc(window: ^Window) {\n\twindow->move("
	expect_completions(t, testkit.join_source(code, ".<|>)\n}\n"), {"Left", "Right"})
	expect_completions(t, testkit.join_source(code, "<|>)\n}\n"), {".Left", "edge =", "distance ="}, {"window ="})
	expect_completions(t, testkit.join_source(code, ".Left, <|>)\n}\n"), {"distance ="}, {"edge =", "window ="})
	expect_completions(t, testkit.join_source(code, "edge = .<|>)\n}\n"), {"Left"})
}

@(test)
values_follow_the_colon_of_a_ternary :: proc(t: ^testing.T) {
	for start in ([]string{"x := true ? 1 : ", "x: int = true ? 1 : ", "x, y := 1, true ? 1 : ", "x := true ? true ? 1 : 2 : ", "x = true ? 1 : ", "turn(.North, true ? 1 : ", "for i := true ? 1 : "}) {
		expect_completions(t, with_types(testkit.join_source(start, "<|>")), {"zone", "turn"}, {"struct {"})
		expect_completions(t, with_types(testkit.join_source(start, "zo<|>")), {"zone"})
	}
	expect_completions(t, with_types("x: <|>"), {"Entity"}, {"zone"})
	expect_completions(t, with_types("x := y.? or_else 1\n\tz: <|>"), {"Entity"}, {"zone"})
}

@(test)
cases_of_an_any_offer_types :: proc(t: ^testing.T) {
	expect_completions(t, with_types("anything: any\n\tswitch value in anything {\n\tcase <|>\n\t}"), {"int", "string", "Entity", "typeid", "map"}, {"zone", "turn", "direction", "cast"})
	expect_completions(t, with_types("anything: any\n\tswitch value in anything {\n\tcase int:\n\tcase in<|>:\n\t}"), {"int"}, {"zone"})
	expect_completions(t, with_types("switch value in shape {\n\tcase <|>\n\t}"), {"Circle"}, {"int", "zone", "map", "context"})
}

@(test)
named_arguments_can_follow_variadic_ones :: proc(t: ^testing.T) {
	expect_after_variadic :: proc(t: ^testing.T, call: string, includes: []string, excludes: []string = nil, loc := #caller_location) {
		expect_completions(t, testkit.join_source("package game\n\nsay :: proc(first: string, args: ..any, sep := \" \", loc := #caller_location) {}\n\nmain :: proc() {\n\t", call, "\n}\n"), includes, excludes, loc = loc)
	}
	expect_after_variadic(t, "say(\"a\", 1, 2, 3, <|>)", {"sep =", "loc ="}, {"first =", "args ="})
	expect_after_variadic(t, "say(\"a\", 1, 2, 3, se<|>", {"sep ="})
	expect_after_variadic(t, "say(\"a\", 1, sep = \"\", <|>)", {"loc ="}, {"sep =", "args ="})
	expect_after_variadic(t, "say(\"a\", <|>)", {"args =", "sep =", "loc ="}, {"first ="})
}

@(test)
offset_of_offers_the_fields_of_its_type :: proc(t: ^testing.T) {
	expect_first_completions(t, with_types("x := offset_of(Entity, <|>)"), {"health", "facing", "allowed", "name"})
	expect_completion_edit(t, "health", `
 package game
 
 Entity :: struct { health: int }
 
-x := offset_of(Entity, he<|>)
+x := offset_of(Entity, health)
`)
	expect_completions(t, with_types("x := offset_of(<|>"), {"Entity"}, {"health"})
	expect_completions(t, with_types("x := size_of(Entity, <|>"), {"zone"}, {"health"})
}

@(test)
variants_without_a_type_are_left_out_of_cases :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nShape :: union { Nope, int }\n\nmain :: proc() {\n\tshape: Shape\n\tswitch value in shape {\n\tcase <|>\n\t}\n}\n", {"int"})
	expect_completions(t, "package game\n\nShape :: union { ^Nope, ^int }\n\nmain :: proc() {\n\tshape: Shape\n\tswitch value in shape {\n\tcase <|>\n\t}\n}\n", {"^int"}, {"^unknown"})
}
