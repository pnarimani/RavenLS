package unit_tests

import "core:testing"

@(test)
names_resolve_to_declarations_in_every_file_of_the_package :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== main.odin
package game

main :: proc() {
	<ref|heal|>(1)
}
=== player.odin
package game

<def|heal|> :: proc(amount: int) {}
`)
}

@(test)
names_resolve_through_imports_and_their_aliases :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== main.odin
package game

import "render"
import <def: alias|r|> "render"

main :: proc() {
	render.<ref: draw|draw|>()
	<ref: alias|r|>.<ref: draw|draw|>()
}
=== render/render.odin
package render

<def: draw|draw|> :: proc() {}
`)
}

@(test)
names_private_to_a_file_stay_in_that_file :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== main.odin
package game

speed :: 1

main :: proc() {
	a := <value: 1|speed|>
	b := <nothing|hidden|>
}
=== other.odin
package game

@(private = "file")
hidden :: 2
=== tagged.odin
#+private file
package game

hidden :: 3
`)
}

@(test)
names_private_to_a_package_are_not_exported :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== main.odin
package game

import "render"

main :: proc() {
	render.<kind: Procedure|draw|>()
	render.<nothing|helper|>()
}
=== render/render.odin
package render

draw :: proc() { helper() }

@(private)
helper :: proc() {}
`)
}

@(test)
locals_shadow_outer_names_only_after_their_declaration :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: global|speed|> := 10

move :: proc() {
	a := <ref: global|speed|>
	<def: outer|speed|> := <ref: global|speed|>
	{
		b := <ref: outer|speed|>
		<def: inner|speed|> := <ref: outer|speed|> + 1
		c := <ref: inner|speed|>
	}
	d := <ref: outer|speed|>
}
`)
}

@(test)
constants_types_and_procedures_are_visible_before_their_declaration :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

move :: proc() {
	a: <ref: type|Point|>
	b := <ref: constant|SPEED|>
	<ref: procedure|helper|>()
	<def: constant|SPEED|> :: 3
	<def: type|Point|> :: struct { x: int }
	<def: procedure|helper|> :: proc() { <ref: procedure|helper|>() }
}
`)
}

@(test)
names_from_an_if_or_switch_header_live_in_all_of_its_branches :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

move :: proc() {
	if <def: if|step|> := 1; <ref: if|step|> > 2 {
		a := <ref: if|step|>
	} else if <ref: if|step|> > 1 {
		b := <ref: if|step|>
	} else {
		c := <ref: if|step|>
	}
	switch <def: switch|kind|> := 1; <ref: switch|kind|> {
	case 1:
		d := <ref: switch|kind|>
	}
	e := <nothing|step|>
}
`)
}

@(test)
when_branches_are_chosen_for_the_configured_target_and_defines :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== odinls.json
{"target": "windows_amd64", "defines": {"FAST": true}}
=== main.odin
package game

when ODIN_OS == .Windows {
	SEPARATOR :: 1
} else {
	SEPARATOR :: 2
}

FAST :: #config(FAST, false)
SLOW :: #config(SLOW, 7)

when FAST && ODIN_ARCH != .arm64 {
	LEVEL :: 3
} else when true {
	LEVEL :: 4
}

main :: proc() {
	a := <value: 1|SEPARATOR|>
	b := <value: 3|LEVEL|>
	c := <value: 7|SLOW|>
	when size_of(rawptr) == 8 {
		wide := 5
	} else {
		wide := "narrow"
	}
	d := <type: int|wide|>
}
`)
}

@(test)
files_for_other_targets_are_ignored :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== odinls.json
{"target": "linux_amd64"}
=== main.odin
package game

main :: proc() {
	<ref|open|>()
}
=== game_windows.odin
package game

open :: proc() {}
=== posix.odin
#+build linux, darwin
package game

<def|open|> :: proc() {}
=== web.odin
#+build js
package game

open :: proc() {}
`)
}

@(test)
labels_resolve_from_every_kind_of_branch :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

try :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	<def: outer|outer|>: for i in 0 ..< 3 {
		<def: inner|inner|>: for {
			if i > 1 { break <ref: outer|outer|> }
			continue <ref: inner|inner|>
		}
		x := try() or_break <ref: outer|outer|>
		y := try() or_continue <ref: outer|outer|>
	}
}
`)
}

@(test)
foreign_procedures_and_libraries_resolve :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

foreign import <def: library|engine|> "engine.a"

@(default_calling_convention = "c")
foreign <ref: library|engine|> {
	<def: procedure|engine_start|> :: proc(level: i32) -> i32 ---
	engine_version: cstring
}

main :: proc() {
	<type: i32|<ref: procedure|engine_start|>(1)|>
	<type: cstring|engine_version|>
	<type: proc "cdecl" (i32) -> i32|engine_start|>
}
`)
}

@(test)
parameters_and_named_results_resolve_inside_the_body :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

heal :: proc(<def: amount|amount|>: int, factor := 1.5) -> (<def: health|health|>: int, ok: bool) {
	<ref: health|health|> = <ref: amount|amount|>
	<type: f64|factor|>
	return
}

main :: proc() {
	heal(<ref: amount|amount|> = 3)
}
`)
}

@(test)
builtin_names_point_into_the_documentation_of_the_compiler :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

import "base:intrinsics"

main :: proc() {
	n := <kind: Builtin|len|>("abc")
	m := intrinsics.<kind: Builtin|count_ones|>(n)
	values: [dynamic]int
	<kind: Procedure|append|>(&values, 1)
	f := <kind: Group|append|>
	p: rawptr = <kind: Nil|nil|>
	q: <kind: Type|int|>
}
`)
}
