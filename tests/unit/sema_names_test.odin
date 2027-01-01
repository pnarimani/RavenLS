package unit_tests

import "core:strings"
import "../testkit"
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
=== ravenls.json5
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
=== ravenls.json5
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
files_for_another_project_are_ignored :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== ravenls.json5
{"target": "linux_amd64"}
=== game/mine.odin
#+build-project-name game, shared
package game

<def|chosen|> :: proc() -> int { return 1 }
=== game/theirs.odin
#+build-project-name other
package game

chosen :: proc() -> string { return "" }
hidden :: 1
=== game/negated.odin
#+build-project-name !other
package game

<def|extra|> :: 5
=== game/not_mine.odin
#+build-project-name !game
package game

extra :: 6
=== game/main.odin
package game

main :: proc() {
	<ref|chosen|>()
	_ = <ref|extra|>
	_ = <nothing|hidden|>
	_ = <nothing|not_mine|>
}
`)
}

@(test)
a_library_is_compiled_for_the_program_that_imports_it :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== ravenls.json5
{"target": "linux_amd64"}
=== game/main.odin
package game

import "../lib"

main :: proc() {
	_ = lib.<ref|WHO|>
}
=== lib/a.odin
#+build-project-name game
package lib

<def|WHO|> :: 1
`)
}

@(test)
the_index_tells_which_program_a_library_is_compiled_for :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	source := `
=== lib/use.odin
package lib

total :: proc() -> int {
	return WH<|>O
}
=== lib/aaa.odin
#+build-project-name !game
package lib

WHO :: 0
=== lib/mine.odin
#+build-project-name game
package lib

<def|WHO|> :: 1
=== game/main.odin
package game

import "../lib"

main :: proc() {
	_ = lib.total()
}
`
	files, _ := testkit.parse_project(source)
	client := testkit.start_indexed_project(t, files)
	defer testkit.disconnect(client)
	expect_definition(client, source)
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

@(test)
types_and_procedures_of_the_compiler_can_be_reached_through_the_builtin_package :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

import "base:builtin"

int :: builtin.i32

main :: proc() {
	a: int
	<type: i32|a|>
	b: builtin.string
	<type: string|b|>
	n := builtin.<kind: Builtin|len|>(b)
	<type: int|n|>
}
`)
}

@(test)
foreign_libraries_are_shared_by_the_files_of_a_package :: proc(t: ^testing.T) {
	convention := "stdcall" if ODIN_OS == .Windows else "cdecl"
	source, _ := strings.replace_all(`
=== main.odin
package game

foreign <ref|engine|> {
	@(link_name = "start")
	engine_start :: proc "system" () ---
}

main :: proc() {
	<type: proc "CONVENTION" ()|engine_start|>
}
=== library.odin
package game

foreign import <def|engine|> "engine.a"
`, "CONVENTION", convention, context.temp_allocator)
	expect_resolution(t, source)
}

@(test)
enum_values_see_the_values_before_them_and_the_names_outside :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: outer|LOW|> :: 4
Level :: enum {
	<def: first|FIRST|> = 1,
	LOW = <ref: outer|LOW|>,
	SAME = <ref: first|FIRST|>,
}

main :: proc() {
	low := <value: 4|Level.LOW|>
	same := <value: 1|Level.SAME|>
}
`)
}

@(test)
a_parameter_is_visible_after_its_own_type :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: type|size|> :: struct { width: int }

grow :: proc(<def: parameter|size|>: ^<ref: type|size|>, other: [size_of(<ref: parameter|size|>)]u8, step := size_of(<ref: parameter|size|>)) -> [size_of(<ref: parameter|size|>)]u8 {
	<ref: parameter|size|>.width += 1
	return {}
}

shrink :: proc(other: ^<ref: type|size|>, <def: both|size|>, more: [size_of(<ref: type|size|>)]u8) {
	_ = <ref: both|size|>
}
`)
}

@(test)
a_result_is_visible_to_the_results_after_it :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: type|size|> :: struct { width: int }

measure :: proc(a: [size_of(<ref: type|size|>)]u8) -> (<def: result|size|>: <ref: type|size|>, b: [size_of(<ref: result|size|>)]u8) {
	return
}
`)
}

@(test)
a_type_parameter_is_visible_after_its_dollar :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: global|T|> :: struct { id: int }

expect :: proc(t: ^<ref: global|T|>, value: $<def: own|T|>, other: <ref: own|T|>) -> <ref: own|T|> {
	return value
}

lookup :: proc(table: map[$<def: key|T|>]<ref: key|T|>) {}

special :: proc(items: $<def: list|T|>/[]<ref: global|T|>) {}

main :: proc() {
	t: T
	<type: f32|expect(&t, f32(1), 2)|>
}
`)
}

@(test)
a_constant_parameter_is_visible_after_its_type :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: global|N|> :: 3

fill :: proc(before: [<ref: global|N|>]int, $<def: own|N|>: [<ref: global|N|>]int, after: [len(<ref: own|N|>)]int) {}

Grid :: struct($<def: size|N|>: int, $M: [<ref: size|N|>]int) {
	cells: [<ref: size|N|>]int,
}
`)
}

@(test)
a_procedure_type_sees_neither_the_parameters_around_it_nor_the_other_way_round :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: global|x|>: int

outer :: proc(<def: outer|x|>: u8, call: proc(y: [size_of(<ref: global|x|>)]u8)) {}

inner :: proc(call: proc(<def: inner|x|>: u8, y: [size_of(<ref: inner|x|>)]u8), y: [size_of(<ref: global|x|>)]u8) {}
`)
}

@(test)
the_attributes_of_a_procedure_see_its_parameters :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: global|finish|> :: proc(tag: int) {}

@(deferred_in = <ref: parameter|finish|>)
start :: proc(<def: parameter|finish|>: int) {}

@(deferred_in = <ref: global|finish|>)
begin :: proc(tag: int) { finish := tag }
`)
}

@(test)
the_library_of_a_foreign_procedure_is_hidden_by_its_parameters :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

foreign import <def: library|engine|> "engine.a"

foreign <ref: library|engine|> {
	start :: proc "c" (path: cstring) ---
}

foreign <ref: parameter|engine|> {
	stop :: proc "c" (<def: parameter|engine|>: int) ---
}
`)
}

@(test)
a_field_is_visible_to_the_fields_after_it :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: global|size|> :: 4

Box :: struct {
	before: [<ref: global|size|>]int,
	<def: field|size|>: [<ref: global|size|>]int,
	after: [<ref: field|size|>]int,
	inner: struct { <def: nested|size|>: [<ref: field|size|>]int, cells: [<ref: nested|size|>]int },
	last: [<ref: field|size|>]int,
	call: proc() -> [<ref: global|size|>]int,
}

Flags :: bit_field u32 {
	<def: bits|size|>: u8 | <ref: global|size|>,
	other: u8 | <ref: bits|size|>,
}
`)
}

@(test)
a_constant_does_not_see_the_variables_beside_it :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: global|size|>: int

main :: proc() {
	<def: outer|size|>: u8
	COUNT :: size_of(<ref: global|size|>)
	Box :: struct { cells: [size_of(<ref: global|size|>)]int }
	cells: [size_of(<ref: outer|size|>)]int
	{
		INNER :: size_of(<ref: outer|size|>)
	}
}
`)
}

@(test)
a_label_hides_other_names_in_its_statement :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: global|next|> := 1

main :: proc() {
	before := <ref: global|next|>
	<def: label|next|>: for step := <ref: label|next|>; <ref: label|next|> < 3; step += 1 {
		inside := <ref: label|next|>
		call := proc() -> int { return <ref: global|next|> }
		break <ref: label|next|>
	}
	after := <ref: global|next|>
	<def: block|next|>: { break <ref: block|next|> }
	<def: hidden|next|>: for {
		<def: local|next|> := 2
		break <ref: local|next|>
	}
}
`)
}

@(test)
every_file_prefers_its_own_foreign_library :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== main.odin
package game

foreign import <def: main|engine|> "engine.a"
foreign <ref: main|engine|> {}
=== other.odin
package game

foreign import <def: other|engine|> "engine.a"
foreign <ref: other|engine|> {}
`)
}

@(test)
every_branch_of_an_undecided_when_sees_its_own_names :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

build :: proc($NAME: string) {
	when NAME == "small" {
		<def: small|SIZE|> :: 1
		a := <ref: small|SIZE|>
	} else when NAME == "large" {
		<def: large|SIZE|> :: 2
		b := <ref: large|SIZE|>
	} else {
		<def: other|SIZE|> :: 3
		c := <ref: other|SIZE|>
	}
}
`)
}

@(test)
attributes_resolve_what_they_name :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def|finish|> :: proc() {}

@(deferred_none = <ref|finish|>)
start :: proc() {}

@(synchronizes = .<value: 2|Acquire|>)
acquire :: proc() {}
`)
}

@(test)
nested_procedures_do_not_see_the_variables_around_them :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

<def: type|size|> :: struct { width: int }

outer :: proc(size: int) {
	<def: local|LIMIT|> :: 4
	@(static) <def: kept|counter|>: int
	inner :: proc(a: <ref: type|size|>) {
		e := <ref: kept|counter|>
		b: <ref: type|size|>
		c := <ref: local|LIMIT|>
		d := <kind: nothing|inside|>
	}
	inside: int
}
`)
}

@(test)
libraries_can_be_renamed_and_unnamed :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

foreign import engine_ "engine.a"
engine :: engine_
foreign <kind: Library|engine|> {}

foreign import "system:sound.lib"
foreign <kind: Library|sound|> {}
`)
}

@(test)
defaults_can_quote_a_parameter :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

check :: proc(<def|condition|>: bool, message := #caller_expression(<ref|condition|>)) {}
`)
}

@(test)
files_for_another_variant_of_a_system_are_left_out :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== phone.odin
#+build darwin:ios
package game

screen :: 1
=== desktop.odin
#+build darwin:default, linux, windows
package game

<def|screen|> :: 2
=== main.odin
package game

main :: proc() { a := <ref|screen|> }
`)
}

@(test)
the_default_variant_of_a_system_is_the_system :: proc(t: ^testing.T) {
	for tag in ([]string{"darwin:default", "darwin:generic", "!darwin:iphone"}) {
		expect_resolution(t, strings.concatenate({`
=== ravenls.json5
{"target": "darwin_arm64"}
=== mac.odin
#+build `, tag, `
package game

<def|screen|> :: 2
=== main.odin
package game

main :: proc() { a := <ref|screen|> }
`}, context.temp_allocator))
	}
}

@(test)
procedures_information_tells_the_calling_convention :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

import "base:runtime"

main :: proc(information: runtime.Type_Info_Procedure) {
	<type: Odin_Calling_Convention|information.convention|>
}
`)
}

@(test)
system_libraries_of_windows_use_its_calling_convention :: proc(t: ^testing.T) {
	expect_resolution(t, `
=== ravenls.json5
{"target": "windows_amd64"}
=== main.odin
package game

<def|FLAG|> :: "a"
@(extra_linker_flags = <ref|FLAG|>)
foreign import lib "system:a.lib"

main :: proc(open: proc "system" ()) {
	<type: proc "stdcall" ()|open|>
}
`)
}

@(test)
nested_procedures_see_the_type_parameters_of_outer_ones_before_anything_resolved_them :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

repeat :: proc($T: typeid, $K: int, step: int, list: [$N]u8) {
	inner :: proc() {
		a := <kind: Constant|K|> + <kind: Constant|N|>
		b: <kind: Type|T|>
		<nothing|step|>()
		<nothing|list|>()
	}
}
`)
}
