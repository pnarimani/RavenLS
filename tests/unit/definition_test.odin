package unit_tests

import "../testkit"
import "core:fmt"
import "core:testing"

@(test)
definition_sees_through_a_using_field :: proc(t: ^testing.T) {
	expect_definition(t, `
package game

Entity :: struct { <def|health|>: int }
Player :: struct { using entity: Entity }

heal :: proc(player: ^Player) {
	player.hea<|>lth += 1
}
`)
}

@(test)
definition_picks_the_overload_that_matches_the_arguments :: proc(t: ^testing.T) {
	expect_definition(t, `
package game

area_circle :: proc(radius: f32) -> f32 { return radius * radius * 3.14 }
<def|area_rect|> :: proc(width, height: int) -> int { return width * height }
area :: proc{area_circle, area_rect}

main :: proc() {
	size := ar<|>ea(2, 3)
}
`)
}

@(test)
definition_offers_every_overload_that_fits_equally_well :: proc(t: ^testing.T) {
	expect_definition(t, `
package game

<def|heal_health|> :: proc(amount: f32) {}
<def|heal_mana|> :: proc(amount: f16) {}
heal_name :: proc(name: string) {}
heal :: proc{heal_health, heal_mana, heal_name}

main :: proc() {
	he<|>al(2.5)
}
`)
}

@(test)
definition_of_an_import_opens_the_package :: proc(t: ^testing.T) {
	expect_definition(t, `
=== main.odin
package game

import "ren<|>der"
=== render/draw.odin
package <def|render|>
=== render/window.odin
package render
`)
}

@(test)
definition_of_a_package_name_in_code_is_its_import :: proc(t: ^testing.T) {
	expect_definition(t, `
=== main.odin
package game

import <def|gfx|> "render"

main :: proc() { g<|>fx.draw() }
=== render/draw.odin
package render

draw :: proc() {}
`)
}

@(test)
definition_finds_nothing_in_literals_and_unknown_names :: proc(t: ^testing.T) {
	expect_no_definition(t, `
package game

main :: proc() { unk<|>nown() }
`)
	expect_no_definition(t, `
package game

count := 1<|>2
`)
}

@(test)
definition_follows_the_configured_subtarget :: proc(t: ^testing.T) {
	expect_definition(t, fmt.tprintf(`=== main.odin
package game

when ODIN_PLATFORM_SUBTARGET == .iPhone {{
	<def|frame|> :: proc() {{}}
}} else {{
	frame :: proc() {{}}
}}

main :: proc() {{
	fr<|>ame()
}}
=== ravenls.json5
{{"odin_root": %q, "check_flags": ["-subtarget:iphone"]}}
`, testkit.fixture_root(context.temp_allocator)))
}
