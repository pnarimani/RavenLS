package unit_tests

import "../testkit"
import "core:testing"

@(private = "file")
TYPES :: `
package game

import "core:strings"

Direction :: enum { North, South }
Directions :: bit_set[Direction]
Vector :: struct { x, y: f32 }
Flags :: bit_field u8 { level: int | 3, is_alive: bool | 1 }
Entity :: struct { using position: Vector, health: int, facing: Direction, flags: Flags, tint: [4]f32 }
Shape :: union { Vector, Entity }

create :: proc() -> ^Entity { return nil }
health_of :: proc(entity: Entity) -> int { return 0 }

main :: proc(entity: ^Entity, entities: #soa[]Entity, list: [dynamic]Entity, shape: Shape, direction: Direction, handle: Maybe(int)) {
	`

@(private = "file")
expect_after :: proc(t: ^testing.T, code: string, includes: []string, excludes: []string = nil, loc := #caller_location) {
	expect_completions(t, testkit.join_source(TYPES, code, "\n}\n"), includes, excludes, loc = loc)
}

@(test)
members_follow_a_dot_in_every_kind_of_code :: proc(t: ^testing.T) {
	for code in ([]string{
		"entity.<|>",
		"entity.he<|>",
		"entity.he<|> = 3",
		"entity.<|>\n\tx := 1",
		"entity.<|>\n\tfoo()",
		"x := entity.<|>",
		"x = 1 + entity.<|>",
		"if entity.<|>",
		"if entity.<|> {\n\t}",
		"if x := entity.<|>",
		"if x := 1; entity.<|>",
		"if !entity.<|>",
		"for entity.<|>",
		"for i := 0; i < entity.<|>",
		"for i in entity.<|>",
		"switch entity.<|>",
		"switch x := entity.<|>",
		"return entity.<|>",
		"defer entity.<|>",
		"health_of(entity.<|>",
		"health_of(1, entity.<|>)",
		"x := Entity{health = entity.<|>",
		"x := Entity{\n\t\thealth = entity.<|>\n\t}",
		"x := []int{entity.<|>",
		"list[entity.<|>",
		"list[entity.<|>]",
		"x := cast(int)entity.<|>",
		"x := &entity.<|>",
		"x := entity.<|> or_else 1",
		"{ entity.<|> }",
		"entity^.<|>",
		"(entity).<|>",
		"create().<|>",
		"list[0].<|>",
		"entity.position.x = entity.<|>",
		"entities[0].<|>",
		"shape.(Entity).<|>",
		"x := Entity{}.<|>",
	}) {
		expect_after(t, code, {"health"}, {"create", "main", "entity", "North"})
	}
}

@(test)
members_are_offered_above_any_statement :: proc(t: ^testing.T) {
	for below in ([]string{"other: {\n\t}", "other: {\n\t\tentity.health = 1\n\t}", "other: {\n\t\tdirection = {}\n\t\treturn\n\t}", "other: int", "other := 1", "other, more := 1, 2", "other: for {\n\t}", "other: switch {\n\t}", "for {\n\t}", "other = 1", "return"}) {
		expect_after(t, testkit.join_source("entity.<|>\n\t", below), {"health"})
		expect_after(t, testkit.join_source("entity.position.<|>\n\t", below), {"x"})
	}
}

@(test)
members_are_offered_in_front_of_a_line_with_more_indentation :: proc(t: ^testing.T) {
	for below in ([]string{"other: {\n\t\t}", "other: int", "other := 1", "other, more := 1, 2", "other: for {\n\t\t}", "other: switch {\n\t\t}", "other = 1"}) {
		expect_after(t, testkit.join_source("entity.<|>\n\t\t", below), {"health"})
	}
}

@(test)
members_include_what_using_brings_in :: proc(t: ^testing.T) {
	expect_after(t, "entity.<|>", {"position", "x", "y", "health", "facing", "flags"})
	expect_after(t, "entities.<|>", {"position", "health"}, {"len"})
	expect_after(t, "entity.flags.<|>", {"level", "is_alive"})
}

@(test)
enum_values_follow_a_type_but_not_a_value :: proc(t: ^testing.T) {
	expect_after(t, "x := Direction.<|>", {"North", "South"}, {"health"})
	expect_after(t, "x := Directions.<|>", {"North", "South"})
	expect_after(t, "x := Flags.<|>", {}, {"level"})
	expect_after(t, "x := Entity.<|>", {}, {"health"})
	expect_after(t, "direction.<|>", {}, {"North"})
}

@(test)
vectors_offer_their_components_and_swizzles :: proc(t: ^testing.T) {
	expect_after(t, "entity.tint.<|>", {"x", "w", "r", "a", "xyz", "rgb"}, {"xx"})
	expect_after(t, "entity.tint.z<|>", {"z", "zx", "zy", "zz"}, {"x", "xy", "zr"})
	expect_after(t, "entity.tint.zy<|>", {"zy", "zyx", "zyzz"}, {"zz"})
	expect_after(t, "entity.tint.rg<|>", {"rg", "rgb", "rgba"}, {"rgx"})
	expect_after(t, "entity.tint.xyzw<|>", {"xyzw"}, {"xyzwx"})
	expect_after(t, "x: [2]f32; x.<|>", {"x", "y", "xy", "r", "g"}, {"z", "xyz", "b"})
	expect_after(t, "x: [5]f32; x.<|>", {}, {"x"})
	expect_after(t, "x: complex64; x.<|>", {}, {"x", "r"})
	expect_after(t, "x: #simd[4]f32; x.<|>", {}, {"x", "xy"})
	expect_after(t, "x: quaternion128; x.<|>", {"x", "w"})
}

@(test)
fields_that_no_declaration_names_are_offered :: proc(t: ^testing.T) {
	expect_after(t, "x: any; x.<|>", {"data", "id"})
	expect_after(t, "list.<|>", {"allocator"}, {"data", "len"})
	expect_after(t, "x: map[string]int; x.<|>", {"allocator"})
	expect_after(t, "x: quaternion128; x.<|>", {"xyz"}, {"id"})
}

@(test)
unions_offer_their_variants_as_assertions :: proc(t: ^testing.T) {
	expect_after(t, "shape.<|>", {"(Vector)", "(Entity)"}, {"health", "?"})
	expect_after(t, "handle.<|>", {"?", "(int)"})
	expect_after(t, "shape.En<|>", {"(Entity)"}, {"(Vector)"})
}

@(test)
packages_offer_what_they_export :: proc(t: ^testing.T) {
	expect_completions(t, `
=== main.odin
package game

import r "render"

main :: proc() {
	r.<|>
}
=== render/render.odin
package render

import "core:strings"

draw :: proc() {}
LIMIT :: 1
@(private)
hidden :: 1
@(private = "file")
secret :: 1
=== render/windows.odin
#+build ` + OTHER_BUILD_TAG + `
package render

only_windows :: 1
`, includes = {"draw", "LIMIT"}, excludes = {"hidden", "secret", "strings", "main", "only_windows"})
	expect_after(t, "x: strings.<|>", {"Builder"}, {"to_upper"})
	expect_after(t, "strings.to_up<|>", {"to_upper"}, {"Builder"})
}

@(private = "file")
METHODS :: `
package game

@(objc_class = "NSObject")
Object :: struct {}
@(objc_type = Object, objc_name = "release")
Object_release :: proc "c" (self: ^Object) {}

@(objc_class = "NSWindow")
Window :: struct { using _: Object, on_close: proc(window: ^Window), title: string }
@(objc_type = Window, objc_name = "alloc", objc_is_class_method = true)
Window_alloc :: proc "c" () -> ^Window { return nil }
@(objc_type = Window, objc_name = "center")
Window_center :: proc "c" (self: ^Window) {}

main :: proc(window: ^Window) {
	`

@(test)
methods_follow_an_arrow :: proc(t: ^testing.T) {
	expect_completions(t, testkit.join_source(METHODS, "window-><|>\n}\n"), {"center", "release", "on_close"}, {"alloc", "title", "main", "Window_center"})
	expect_completions(t, testkit.join_source(METHODS, "if window->ce<|>\n}\n"), {"center"}, {"release"})
	expect_completions(t, testkit.join_source(METHODS, "x := Window.<|>\n}\n"), {"alloc"}, {"title"})
	expect_completions(t, testkit.join_source(METHODS, "window.<|>\n}\n"), {"title", "on_close"}, {"alloc"})
}

@(test)
nothing_follows_a_dot_after_something_unknown :: proc(t: ^testing.T) {
	expect_no_completions(t, testkit.join_source(TYPES, "missing.<|>\n}\n"))
	expect_no_completions(t, testkit.join_source(TYPES, "entity.missing.<|>\n}\n"))
	expect_no_completions(t, testkit.join_source(TYPES, "x := 1; x.<|>\n}\n"))
}

@(test)
every_target_of_an_assignment_offers_members :: proc(t: ^testing.T) {
	for code in ([]string{
		"entity.health, entity.<|>",
		"entity.health, entity.he<|>",
		"entity.health, entity.position.x, entity.<|>",
		"count, entity.<|> = 1, 2",
		"count, entity.<|>\n\tx := 1",
		"for entity.health, entity.<|>",
		"entity.<|>, entity.facing",
	}) {
		expect_after(t, code, {"health"})
	}
}

@(test)
components_are_reached_through_using :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nBody :: struct { using position: [3]f32, mass: f32 }\n\nmain :: proc(body: ^Body) {\n\tbody.<|>\n}\n", {"position", "mass", "x", "y", "z"}, {"w"})
}

@(test)
variants_without_a_type_are_left_out_of_type_assertions :: proc(t: ^testing.T) {
	expect_completions(t, "package game\n\nShape :: union { Nope, int }\n\nmain :: proc() {\n\tshape: Shape\n\tshape.<|>\n}\n", {"(int)"})
	expect_completions(t, "package game\n\nShape :: union { ^^Nope, ^int }\n\nmain :: proc() {\n\tshape: Shape\n\tshape.<|>\n}\n", {"(^int)"}, {"(^^unknown)"})
}
