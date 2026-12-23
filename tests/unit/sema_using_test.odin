package unit_tests

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"

@(test)
using_a_field_exposes_nested_members_through_pointers :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Vector :: struct { <def: x|x|>, y: f32 }
Entity :: struct { using position: Vector, <def: health|health|>: int }
Player :: struct { using entity: ^Entity }

heal :: proc(player: ^Player) {
	player.<ref: health|health|> += 1
	<type: f32|player.<ref: x|x|>|>
	<type: f32|player.entity.position.x|>
}
`)
}

@(test)
using_an_unnamed_field_exposes_its_members :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Color :: struct #raw_union {
	using _: struct { r, g, b, a: u8 },
	value: u32,
}

main :: proc(color: Color) {
	<type: u8|color.g|>
}
`)
}

@(test)
using_an_array_field_exposes_its_components :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Entity :: struct { using position: [3]f32 }

main :: proc(entity: Entity) {
	<type: f32|entity.y|>
}
`)
}

@(test)
a_field_of_the_struct_wins_over_one_that_using_brings_in :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Inner :: struct { x: int }
Outer :: struct { using inner: Inner, <def|x|>: f32 }

main :: proc(outer: Outer) {
	outer.<ref|x|> = 1
}
`)
}

@(test)
subtype_fields_do_not_expose_their_members :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Entity :: struct { health: int }
Frog :: struct { #subtype entity: Entity }

touch :: proc(entity: ^Entity) -> f32 { return 1 }

main :: proc(frog: ^Frog) {
	frog.<nothing|health|> = 1
	<type: f32|touch(frog)|>
}
`)
}

@(test)
using_a_parameter_exposes_its_members_in_the_body :: proc(t: ^testing.T) {
	expect_resolution(t, `
#+feature using-stmt
package game

Entity :: struct { <def: health|health|>: int }

heal :: proc(using entity: ^Entity, amount: int) {
	<ref: health|health|> += amount
	<type: int|health|>
}
`)
}

@(test)
using_statements_work_on_values_enums_and_packages :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== main.odin
#+feature using-stmt
package game

import "render"

Direction :: enum { <def: north|North|>, South }
Entity :: struct { <def: health|health|>: int }

main :: proc() {
	entity: Entity
	a := <nothing|health|>
	{
		using entity
		<ref: health|health|> = 3
	}
	{
		using Direction
		facing := <ref: north|North|>
		<type: Direction|facing|>
	}
	{
		using render
		<ref: draw|draw|>()
	}
	b := <nothing|North|>
}
=== render/render.odin
package render

<def: draw|draw|> :: proc() {}
`)
}

@(test)
using_a_declaration_exposes_the_members_of_the_new_variable :: proc(t: ^testing.T) {
	expect_resolution(t, `
#+feature using-stmt
package game

Entity :: struct { <def: health|health|>: int }

main :: proc() {
	using entity := Entity{health = 3}
	<ref: health|health|> = 4
	<type: Entity|entity|>
}
`)
}

@(test)
a_local_declared_before_using_keeps_its_name_and_inner_scopes_shadow :: proc(t: ^testing.T) {
	expect_resolution(t, `
#+feature using-stmt
package game

Entity :: struct { <def: field|health|>: int }

main :: proc(entity: Entity) {
	<def: local|health|> := 1.5
	using entity
	a := <ref: local|health|>
	{
		using entity
		b := <ref: field|health|>
	}
}
`)
}

@(test)
using_a_global_exposes_its_fields_in_nested_procedures :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Point :: struct { x: int }
Shape :: struct { center: Point }
x :: "outer"

origin: Point
shape: Shape

main :: proc(point: Point) {
	{
		using origin
		inner :: proc() -> int { return <type: int|x|> }
	}
	{
		using point
		inner :: proc() -> string { return <type: untyped string|x|> }
	}
	{
		using shape.center
		inner :: proc() -> string { return <type: untyped string|x|> }
	}
}
`)
}

@(test)
structs_that_use_each_other_are_searched_once :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	NAMES :: []string{"A", "B", "C", "D", "E", "F", "G", "H"}
	b := strings.builder_make()
	strings.write_string(&b, "\npackage game\n\n")
	for name in NAMES {
		fmt.sbprintf(&b, "%s :: struct {{", name)
		for other in NAMES {
			fmt.sbprintf(&b, " using %s_%s: ^%s,", strings.to_lower(name), strings.to_lower(other), other)
		}
		fmt.sbprintf(&b, "%s }\n", " x: int" if name == "H" else "")
	}
	strings.write_string(&b, "\nmain :: proc(using a: A) { print(a.missing, a->missing(), missing, <|>x) }\n")
	started := time.tick_now()
	expect_hover(t, strings.to_string(b), "x: int")
	testing.expectf(t, time.tick_since(started) < time.Second, "the lookup took %v", time.tick_since(started))
}
