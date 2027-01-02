package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"

@(test)
references_skip_a_shadowing_local :: proc(t: ^testing.T) {
	expect_references(t, `
package game

<ref|speed|> := 10

move :: proc() -> int { return <ref|sp<|>eed|> * 2 }
stop :: proc() -> int { speed := 0; return speed }
`)
}

@(test)
references_to_a_local_stay_inside_its_scope :: proc(t: ^testing.T) {
	expect_references(t, `
package game

move :: proc(speed: int) -> int {
	before := speed
	{
		<ref|speed|> := before
		<ref|speed|> += 1
		before = <ref|spe<|>ed|>
	}
	return speed + before
}
`)
}

@(test)
references_to_a_parameter_include_named_arguments :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/player.odin
package game

heal :: proc(<ref|am<|>ount|>: int, times := 1) -> int { return <ref|amount|> * times }
=== main.odin
package main

import "game"

main :: proc() {
	amount := 3
	game.heal(<ref|amount|> = amount, times = 2)
}
`)
}

@(test)
references_to_a_named_result :: proc(t: ^testing.T) {
	expect_references(t, `
package game

measure :: proc() -> (<ref|width|>, height: int) {
	<ref|wid<|>th|> = 1
	return <ref|width|>, 2
}
`)
}

@(test)
references_to_a_label :: proc(t: ^testing.T) {
	expect_references(t, `
package game

search :: proc(rows: [][]int) {
	outer := 1
	<ref|outer|>: for row in rows {
		for cell in row {
			if cell == 1 { continue <ref|ou<|>ter|> }
			break <ref|outer|>
		}
	}
}
`)
}

@(test)
references_to_the_variables_of_loops_and_switches :: proc(t: ^testing.T) {
	expect_references(t, `
package game

sum :: proc(values: []int) {
	for &<ref|val<|>ue|>, index in values { <ref|value|> += index }
	for value in values { _ = value }
}
`)
	expect_references(t, `
package game

Shape :: union { int, f32 }

grow :: proc(shape: Shape) {
	switch <ref|inner|> in shape {
	case int:
		_ = <ref|inner|> + 1
	case f32:
		_ = <ref|inn<|>er|> * 2
	}
}
`)
}

@(test)
references_to_a_generic_parameter :: proc(t: ^testing.T) {
	expect_references(t, `
package game

first :: proc(items: []$<ref|It<|>em|>) -> <ref|Item|> {
	copied: <ref|Item|> = items[0]
	return copied
}

last :: proc(items: []$Item) -> Item { return items[0] }
`)
}

@(test)
references_to_a_field_see_through_using_and_literals :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/entity.odin
package game

Entity :: struct { <ref|hea<|>lth|>: int }
Player :: struct { using entity: Entity, armour: int }
Rock :: struct { health: int }

create :: proc() -> Player {
	rock := Rock{health = 1}
	rock.health = 2
	return {entity = {<ref|health|> = 3}}
}

drain :: proc(using player: ^Player) {
	<ref|health|> -= 1
	player.entity.<ref|health|> -= 1
}

grow :: proc() { health := 1; _ = health; _ = offset_of(Entity, <ref|health|>) }
=== main.odin
package main

import "game"

main :: proc() {
	player := game.Player{<ref|health|> = 1}
	player.<ref|health|> += 1
	pointer := &player
	pointer.<ref|health|> += 1
}
`)
}

@(test)
references_to_a_field_of_a_generic_struct :: proc(t: ^testing.T) {
	expect_references(t, `
package game

Pool :: struct($T: typeid) { <ref|it<|>ems|>: [dynamic]T, count: int }

add :: proc(pool: ^Pool($T), item: T) { append(&pool.<ref|items|>, item) }

main :: proc() {
	numbers: Pool(int)
	clear(&numbers.<ref|items|>)
}
`)
}

@(test)
references_to_an_enum_value_include_implicit_selectors :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/direction.odin
package game

Direction :: enum { <ref|Nor<|>th|>, South }
Pole :: enum { North, South }
Directions :: bit_set[Direction]

ALL :: Directions{.<ref|North|>, .South}
names := [Direction]string{.<ref|North|> = "n", .South = "s"}
pole := Pole.North

turn :: proc(to: Direction) {
	switch to {
	case .<ref|North|>:
	case .South:
	}
	if to == .<ref|North|> || .<ref|North|> in ALL { turn(.<ref|North|>) }
}
=== main.odin
package main

import "game"

main :: proc() {
	game.turn(.<ref|North|>)
	facing := game.Direction.<ref|North|>
	facing = .<ref|North|>
}
`)
}

@(test)
references_to_types_constants_and_procedures_cross_packages :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/entity.odin
package game

<ref|Ent<|>ity|> :: struct { next: ^<ref|Entity|> }
Entities :: [dynamic]<ref|Entity|>

find :: proc(all: []<ref|Entity|>) -> (found: ^<ref|Entity|>) { return cast(^<ref|Entity|>)&all[0] }
=== main.odin
package main

import "game"
import other "game"

Entity :: struct {}

main :: proc() {
	one := game.<ref|Entity|>{}
	two: map[string]other.<ref|Entity|>
	three: Entity
}
`)
	expect_references(t, `
=== game/limits.odin
package game

<ref|LI<|>MIT|> :: 4
slots: [<ref|LIMIT|>]int
=== main.odin
package main

import "game"

when game.<ref|LIMIT|> > 3 { big :: true }
buffer: [game.<ref|LIMIT|> * 2]int
`)
}

@(test)
references_to_a_procedure_include_calls_through_its_groups :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/area.odin
package game

circle :: proc(radius: f32) {}
<ref|re<|>ct|> :: proc(width, height: int) {}
area :: proc{circle, <ref|rect|>}
size :: area
=== main.odin
package main

import "game"

any_area :: proc{game.area}

main :: proc() {
	game.<ref|area|>(1, 2)
	game.area(2.5)
	game.<ref|rect|>(3, 4)
	game.<ref|size|>(1, 2)
	<ref|any_area|>(1, 2)
}
`)
}

@(test)
references_reach_closed_files_that_only_name_a_group :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/area.odin
package game

circle :: proc(radius: f32) {}
<ref|re<|>ct|> :: proc(width, height: int) {}
area :: proc{circle, <ref|rect|>}
=== by_group/by_group.odin
package by_group

import "../game"

main :: proc() {
	game.<ref|area|>(1, 2)
	game.area(2.5)
}
=== by_name/by_name.odin
package by_name

import other "../game"

main :: proc() {
	other.<ref|rect|>(3, 4)
}
=== stranger/stranger.odin
package stranger

rect, area: int
`)
}

@(test)
references_to_a_group_include_every_call_that_names_it :: proc(t: ^testing.T) {
	expect_references(t, `
package game

circle :: proc(radius: f32) {}
rect :: proc(width, height: int) {}
<ref|ar<|>ea|> :: proc{circle, rect}

main :: proc() {
	<ref|area|>(1, 2)
	<ref|area|>(2.5)
	rect(1, 2)
}
`)
}

@(test)
references_at_a_group_call_are_those_of_the_member_it_picks :: proc(t: ^testing.T) {
	expect_references(t, `
package game

circle :: proc(radius: f32) {}
<ref|rect|> :: proc(width, height: int) {}
area :: proc{circle, <ref|rect|>}

main :: proc() {
	<ref|ar<|>ea|>(1, 2)
	area(2.5)
}
`)
}

@(test)
references_to_an_import_stay_in_its_file :: proc(t: ^testing.T) {
	expect_references(t, `
=== main.odin
package main

import <ref|text|> "core:strings"

upper :: proc(s: string) -> <ref|te<|>xt|>.Builder {
	<ref|text|>.contains(s, "a")
	return {}
}
=== other.odin
package main

import text "core:strings"

builder: text.Builder
`)
	expect_references(t, `
package main

import <ref|"core:strings"|>

builder: <ref|str<|>ings|>.Builder
`)
}

@(test)
references_to_a_package_are_its_clauses_imports_and_names :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/player.odin
package <ref|ga<|>me|>

heal :: proc() {}
=== game/enemy.odin
package <ref|game|>
=== main.odin
package main

import <ref|"game"|>

main :: proc() { <ref|game|>.heal() }
=== tools/tool.odin
package tools

import <ref|g|> "../game"

run :: proc() { <ref|g|>.heal() }
`)
}

@(test)
references_to_foreign_names_and_libraries :: proc(t: ^testing.T) {
	expect_references(t, `
package game

foreign import <ref|li<|>bc|> "system:c"

foreign <ref|libc|> {
	puts :: proc(text: cstring) -> i32 ---
}
`)
	expect_references(t, `
package game

foreign import libc "system:c"

foreign libc {
	<ref|pu<|>ts|> :: proc(text: cstring) -> i32 ---
}

main :: proc() { <ref|puts|>("a") }
`)
}

@(test)
references_in_attributes :: proc(t: ^testing.T) {
	expect_references(t, `
package game

PREFIX :: "game_"

@(deferred_in = <ref|clo<|>se|>)
open :: proc(name: string) {}

<ref|close|> :: proc(name: string) {}

@(link_name = PREFIX + "start")
start :: proc() {}
`)
}

@(test)
references_to_a_method_include_calls_by_its_other_name :: proc(t: ^testing.T) {
	expect_references(t, `
package game

@(objc_class = "NSWindow")
Window :: struct {}

@(objc_type = Window, objc_name = "close")
<ref|Window<|>_close|> :: proc "c" (self: ^Window) {}

main :: proc() {
	window: ^Window
	window-><ref|close|>()
	<ref|Window_close|>(window)
}
`)
}

@(test)
references_leave_the_declaration_out_when_asked :: proc(t: ^testing.T) {
	expect_references_without_declaration(t, `
=== game/score.odin
package game

when ODIN_OS == .Windows { score := 1 } else { score := 2 }
=== main.odin
package main

import "game"

main :: proc() { game.<ref|sco<|>re|> += 1 }
`)
}

@(test)
references_to_a_package_without_its_clauses :: proc(t: ^testing.T) {
	expect_references_without_declaration(t, `
=== game/player.odin
package ga<|>me
=== main.odin
package main

import <ref|"game"|>
`)
}

@(test)
references_to_private_names_stay_where_they_are_visible :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/a.odin
package game

@(private = "file")
<ref|se<|>ed|> := 1

next :: proc() -> int { return <ref|seed|> }
=== game/b.odin
package game

@(private = "file")
seed := 2

other :: proc() -> int { return seed }
`)
}

@(test)
references_in_the_workspace_to_a_name_of_a_library :: proc(t: ^testing.T) {
	expect_library_references(t, `
=== main.odin
package main

import "core:strings"
import "tools"

main :: proc() {
	strings.<ref|split|>("a,b", ",")
	strings.split("a,b", ',')
	strings.<ref|split_<|>by_text|>("a", "b")
}
=== tools/tools.odin
package tools

import str "core:strings"

cut :: proc() { str.<ref|split_by_text|>("a", "b") }
split_by_text :: proc() { split_by_text() }
`, "strings/strings.odin", "split_by_text")
}

@(test)
references_reach_inactive_branches_and_files_for_other_targets :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/clock.odin
package game

Clock :: struct { <ref|sta<|>rt|>: int }

when ODIN_OS == .Windows {
	reset :: proc(clock: ^Clock) { clock.<ref|start|> = 0 }
} else when ODIN_OS == .Linux {
	reset :: proc(clock: ^Clock) { only_here().<ref|start|> = 0 }
	only_here :: proc() -> ^Clock { return nil }
} else {
	reset :: proc(clock: ^Clock) { clock.<ref|start|> = 1 }
}
=== game/clock_windows.odin
package game

ticks :: proc() -> Clock { return {<ref|start|> = 1} }
=== game/clock_linux.odin
package game

read :: proc() -> int { return ticks().<ref|start|> }
ticks :: proc() -> Clock { return {<ref|start|> = 2} }
=== game/clock_js.odin
#+build js
package game

read :: proc(clock: Clock) -> int { return clock.<ref|start|> }
`)
}

@(test)
references_join_the_declarations_of_all_targets :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/open.odin
package game

load :: proc() { <ref|op<|>en|>("a") }
=== game/open_windows.odin
package game

<ref|open|> :: proc(path: string) {}
again :: proc() { <ref|open|>("b") }
=== game/open_linux.odin
package game

<ref|open|> :: proc(path: string) {}
=== game/open_darwin.odin
package game

<ref|open|> :: proc(path: string) {}
`)
	expect_references(t, `
package game

save :: proc() -> int {
	when ODIN_OS == .Windows {
		<ref|size|> := 1
	} else when ODIN_OS == .Linux {
		<ref|size|> := 2
	} else {
		<ref|size|> := 3
	}
	return <ref|si<|>ze|>
}
`)
}

@(test)
references_follow_unsaved_text :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project("\n=== main.odin\npackage main\n\nscore := 1\n=== other.odin\npackage main\n\ntotal := 2\n")
	client := testkit.start_indexed_project(t, files)
	defer testkit.disconnect(client)
	type_in_editor(client, `
=== other.odin
 package main
 
-total := 2
+total := score
`)
	expect_references(client, `
=== main.odin
package main

<ref|sco<|>re|> := 1
=== other.odin
package main

total := <ref|score|>
`)
}

@(test)
nothing_refers_to_literals_and_unknown_names :: proc(t: ^testing.T) {
	expect_no_references(t, "\npackage game\n\nname := \"na<|>me\"\n")
	expect_no_references(t, "\npackage game\n\nname := miss<|>ing\n")
}

@(test)
references_to_a_type_include_lists_without_names :: proc(t: ^testing.T) {
	expect_references(t, `
package game

<ref|Er<|>ror|> :: enum { None }
Callback :: proc(int, <ref|Error|>) -> (^<ref|Error|>, <ref|Error|>)

load :: proc(call: proc(<ref|Error|>)) -> (int, <ref|Error|>) {
	return 0, .None
}
`)
}

@(test)
references_to_a_foreign_library_stay_in_its_file :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/sound.odin
package game

foreign import <ref|li<|>b|> "system:sound"
foreign <ref|lib|> {
	play :: proc() ---
}
=== game/video.odin
package game

foreign import lib "system:video"
foreign lib {
	draw :: proc() ---
}
`)
}

@(test)
references_to_a_foreign_library_reach_files_without_their_own :: proc(t: ^testing.T) {
	expect_references(t, `
=== game/sound.odin
package game

foreign import <ref|li<|>b|> "system:sound"
=== game/video.odin
package game

foreign <ref|lib|> {
	draw :: proc() ---
}
`)
}

@(test)
references_to_a_local_stay_in_its_branch_if_nothing_outside_uses_it :: proc(t: ^testing.T) {
	expect_references(t, `
package game

main :: proc() {
	when ODIN_DEBUG {
		<ref|st<|>ate|> := 1
		_ = <ref|state|>
	} else {
		state := 2
		_ = state
	}
}
`)
}

@(test)
references_come_in_parts_if_the_client_wants_them :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(`
=== game/player.odin
package game

Pla<|>yer :: struct {}
=== game/world.odin
package game

players: [2]Player
=== main.odin
package main

import "game"

player: game.Player
`)
	client := testkit.start_indexed_project(t, files)
	defer testkit.disconnect(client)
	main := files[0]
	params := lsp.Reference_Params {
		text_document        = {testkit.uri_in(client, main.path)},
		position             = testkit.position_in(client, main.source.text, main.source.cursor.?),
		partial_result_token = lsp.Request_Id("part"),
	}
	params.ctx.include_declaration = true
	id := testkit.send_request(client, "textDocument/references", params)
	count := 0
	for _ in 0 ..< 2 {
		message, _ := testkit.wait_for_call(client, .Notification, lsp.PROGRESS)
		part: lsp.Partial_Locations
		testing.expect(t, lsp.decode(message.params, &part))
		testing.expect_value(t, part.token, lsp.Request_Id("part"))
		count += len(part.value)
	}
	testing.expect_value(t, count, 3)
	answer, _ := testkit.wait_for_answer(client, id)
	testing.expect_value(t, answer.result, "[]")
}

@(private = "file")
SHARED_CODE :: `
=== game/ravenls.json5
{"collections": {"game": ".", "shared": "../shared"}}`

@(test)
references_from_a_collection_outside_the_workspace :: proc(t: ^testing.T) {
	expect_references(t, SHARED_CODE + `
=== game/shapes/shapes.odin
package shapes

<ref|ar<|>ea|> :: proc() {}
=== game/main.odin
package main

import "shared:report"

main :: proc() { report.report() }
=== shared/report/report.odin
package report

import "game:shapes"

report :: proc() { shapes.<ref|area|>() }
=== shared/other/other.odin
package other

area :: proc() {}
show :: proc() { area() }
`)
	expect_references(t, SHARED_CODE + `
=== game/shapes/shapes.odin
package <ref|sha<|>pes|>
=== shared/report/report.odin
package report

import <ref|"game:shapes"|>
`)
}

@(test)
references_to_a_package_skip_another_folder_of_the_same_name :: proc(t: ^testing.T) {
	expect_references(t, `
=== first/tools/tools.odin
package <ref|too<|>ls|>
=== second/tools/tools.odin
package tools
=== main.odin
package main

import <ref|"first/tools"|>
import other "second/tools"

main :: proc() {
	<ref|tools|>.run()
	{
		tools := 1
		print(tools)
	}
}
`)
}

@(test)
references_begin_in_the_file_and_package_at_hand :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(`
=== zoo/zoo.odin
package zoo

ope<|>n :: proc() {}
=== zoo/visit.odin
package zoo

visit :: proc() { open() }
=== a/a.odin
package a

import "../zoo"

main :: proc() { zoo.open() }
`)
	client := testkit.start_indexed_project(t, files)
	defer testkit.disconnect(client)
	code := testkit.code_at(client, "zoo/zoo.odin")
	params := lsp.Reference_Params{text_document = {testkit.uri_in(client, "zoo/zoo.odin")}, position = testkit.position_in(client, code, strings.index(code, "open"))}
	locations, _ := testkit.request_result(client, "textDocument/references", params, []lsp.Location)
	if testing.expect_value(t, len(locations), 2) {
		testing.expect_value(t, testkit.document_path(client, locations[0].uri), "zoo/visit.odin")
	}
}

@(test)
references_follow_a_group_into_packages_that_never_import_its_members :: proc(t: ^testing.T) {
	expect_references(t, `
=== engine/engine.odin
package engine

<ref|st<|>art|> :: proc() {}
=== facade/facade.odin
package facade

import "../engine"

begin :: proc{engine.<ref|start|>}
=== app/app.odin
package app

import "../facade"

main :: proc() { facade.<ref|begin|>() }
`)
}

@(test)
references_to_a_field_reach_packages_that_get_its_type_from_elsewhere :: proc(t: ^testing.T) {
	expect_references(t, `
=== shapes/shapes.odin
package shapes

Shape :: struct { <ref|si<|>ze|>: int }
=== store/store.odin
package store

import "../shapes"

current :: proc() -> shapes.Shape { return {} }
=== app/app.odin
package app

import "../store"

main :: proc() { _ = store.current().<ref|size|> }
`)
}
