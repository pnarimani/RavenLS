package unit_tests

import "../../src/lsp"
import "../testkit"
import "core:strings"
import "core:testing"

@(test)
rename_changes_a_local_and_its_usages :: proc(t: ^testing.T) {
	expect_rename(t, "total", `
 package game

 main :: proc() {
-	co<|>unt := 1
-	count += 2
+	total := 1
+	total += 2
 	{
 		count := 3
 		_ = count
 	}
-	_ = count
+	_ = total
 }
`)
}

@(test)
rename_reaches_files_and_packages :: proc(t: ^testing.T) {
	expect_rename(t, "Hero", `
=== game/player.odin
 package game

-Pla<|>yer :: struct { friend: ^Player }
+Hero :: struct { friend: ^Hero }
=== game/world.odin
 package game

-players: [dynamic]Player
+players: [dynamic]Hero
=== main.odin
 package main

 import "game"

-player: game.Player
+player: game.Hero
`)
}

@(test)
rename_of_a_parameter_changes_named_arguments :: proc(t: ^testing.T) {
	expect_rename(t, "distance", `
=== game/player.odin
 package game

-move :: proc(st<|>ep: int) { _ = step }
+move :: proc(distance: int) { _ = distance }
=== main.odin
 package main

 import "game"

 main :: proc() {
 	step := 1
-	game.move(step = step)
+	game.move(distance = step)
 }
`)
}

@(test)
rename_of_a_field_reaches_literals_and_values_that_use_it :: proc(t: ^testing.T) {
	expect_rename(t, "horizontal", `
 package game

-Point :: struct { <|>x, y: int }
+Point :: struct { horizontal, y: int }
 Player :: struct { using position: Point, name: string }
 Other :: struct { x: int }

 main :: proc() {
-	point := Point{x = 1}
+	point := Point{horizontal = 1}
 	player: Player
-	player.x = point.x
-	player.position.x = 2
+	player.horizontal = point.horizontal
+	player.position.horizontal = 2
 	using player
-	x = 3
+	horizontal = 3
 	other := Other{x = 1}
 }
`)
}

@(test)
rename_of_an_enum_value_changes_implicit_selectors :: proc(t: ^testing.T) {
	expect_rename(t, "Up", `
 package game

-Direction :: enum { No<|>rth, South }
+Direction :: enum { Up, South }
 Pole :: enum { North }

 main :: proc() {
-	direction: Direction = .North
+	direction: Direction = .Up
 	pole: Pole = .North
-	if direction == .North { direction = Direction.North }
+	if direction == .Up { direction = Direction.Up }
 }
`)
}

@(test)
rename_of_a_group_or_its_member_leaves_the_other_alone :: proc(t: ^testing.T) {
	expect_rename(t, "add_whole", `
 package game

-add_int :: proc(a: int) {}
+add_whole :: proc(a: int) {}
 add_text :: proc(a: string) {}
-add :: proc{add_int, add_text}
+add :: proc{add_whole, add_text}

-main :: proc() { add(1); add_<|>int(2) }
+main :: proc() { add(1); add_whole(2) }
`)
	expect_rename(t, "insert", `
 package game

 add_int :: proc(a: int) {}
 add_text :: proc(a: string) {}
-add :: proc{add_int, add_text}
+insert :: proc{add_int, add_text}

-main :: proc() { a<|>dd(1); add("a") }
+main :: proc() { insert(1); insert("a") }
`)
}

@(test)
rename_of_an_alias_leaves_the_name_behind_it_alone :: proc(t: ^testing.T) {
	expect_rename(t, "Place", `
 package game

 Point :: struct {}
-Posi<|>tion :: Point
-place: Position
+Place :: Point
+place: Place
 point: Point
`)
}

@(test)
rename_of_an_import_changes_its_alias :: proc(t: ^testing.T) {
	expect_rename(t, "str", `
=== main.odin
 package main

-import "core:strings"
+import str "core:strings"

-builder: str<|>ings.Builder
+builder: str.Builder
=== other.odin
 package main

 import "core:strings"

 other: strings.Builder
`)
	expect_rename(t, "text", `
 package main

-import st<|>r "core:strings"
+import text "core:strings"

-builder: str.Builder
+builder: text.Builder
`)
	expect_rename(t, "strings", `
 package main

-import st<|>r "core:strings"
+import "core:strings"

-builder: str.Builder
+builder: strings.Builder
`)
}

@(test)
rename_of_a_package_changes_its_clauses :: proc(t: ^testing.T) {
	expect_rename(t, "play", `
=== game/player.odin
-package ga<|>me
+package play
=== game/world.odin
-package game
+package play
=== main.odin
 package main

 import "game"
`)
}

@(test)
rename_keeps_the_name_the_linker_knows :: proc(t: ^testing.T) {
	expect_rename(t, "write_text", `
 package game

 foreign import lib "system:c"

 @(link_prefix = "c_")
 foreign lib {
-	pu<|>ts :: proc(text: cstring) -> i32 ---
+	@(link_name="c_puts")
+	write_text :: proc(text: cstring) -> i32 ---
 }

-main :: proc() { puts("hello") }
+main :: proc() { write_text("hello") }
`)
	expect_rename(t, "begin", `
 package game

 @(export)
-sta<|>rt :: proc "c" () {}
+@(link_name="start")
+begin :: proc "c" () {}
`)
	expect_rename(t, "begin", `
 package game

 @(export, link_name = "game_start")
-sta<|>rt :: proc "c" () {}
+begin :: proc "c" () {}
`)
}

@(test)
rename_of_a_label :: proc(t: ^testing.T) {
	expect_rename(t, "rows", `
 package game

 main :: proc() {
 	outer := 1
-	outer: for {
-		for { break ou<|>ter }
+	rows: for {
+		for { break rows }
 	}
 	_ = outer
 }
`)
}

@(test)
rename_reaches_declarations_and_usages_of_other_targets :: proc(t: ^testing.T) {
	expect_rename(t, "launch", `
=== game/start_windows.odin
 package game

-start :: proc() {}
+launch :: proc() {}
=== game/start_linux.odin
 package game

-start :: proc() {}
+launch :: proc() {}
=== game/start_darwin.odin
 package game

-start :: proc() {}
+launch :: proc() {}
=== main.odin
 package main

 import "game"

-main :: proc() { game.sta<|>rt() }
+main :: proc() { game.launch() }
`)
}

@(test)
rename_reaches_the_variants_of_a_system :: proc(t: ^testing.T) {
	expect_rename(t, "launch", `
=== ravenls.json5
 {"target": "darwin_arm64"}
=== game/start_phone.odin
 #+build darwin:ios
 package game

-start :: proc() {}
+launch :: proc() {}
=== game/start_desktop.odin
 #+build darwin:default
 package game

-start :: proc() {}
+launch :: proc() {}
=== main.odin
 package main

 import "game"

-main :: proc() { game.sta<|>rt() }
+main :: proc() { game.launch() }
`)
}

@(test)
rename_leaves_the_name_of_a_build_setting_alone :: proc(t: ^testing.T) {
	expect_rename(t, "IS_SLOW", `
 package game

-SL<|>OW :: #config(SLOW, false)
-is_slow := SLOW
+IS_SLOW :: #config(SLOW, false)
+is_slow := IS_SLOW
`)
}

@(test)
rename_of_a_name_after_unusual_characters :: proc(t: ^testing.T) {
	expect_rename(t, "größe", `
 package game

-main :: proc() { text := "日本😀"; länge := len(text); _ = "😀"; _ = lä<|>nge }
+main :: proc() { text := "日本😀"; größe := len(text); _ = "😀"; _ = größe }
`)
}

@(test)
rename_refuses_names_that_are_not_valid :: proc(t: ^testing.T) {
	source :: `
package game

main :: proc() { co<|>unt := 1; _ = count }
`
	expect_refused_rename(t, "", "the new name is empty", source)
	expect_refused_rename(t, "for", "is a keyword", source)
	expect_refused_rename(t, "context", "is a keyword", source)
	expect_refused_rename(t, "2nd", "is not a valid name", source)
	expect_refused_rename(t, "a b", "is not a valid name", source)
	expect_refused_rename(t, "a.b", "is not a valid name", source)
	expect_refused_rename(t, "_", "is not a name", source)
}

@(test)
rename_refuses_a_name_declared_in_the_same_scope :: proc(t: ^testing.T) {
	expect_refused_rename(t, "total", "already declared in ", `
package game

main :: proc() {
	co<|>unt := 1
	total := 2
}
`)
	expect_refused_rename(t, "World", "already declared in game/world_windows.odin:3", `
=== game/player.odin
package game

Pla<|>yer :: struct {}
=== game/world_windows.odin
package game

World :: struct {}
`)
	expect_refused_rename(t, "to", "already declared in ", `
package game

move :: proc(fr<|>om, to: int) {}
`)
	expect_refused_rename(t, "moved", "already declared in ", `
package game

move :: proc(fr<|>om: int) -> (moved: bool) { return }
`)
	expect_refused_rename(t, "count", "already declared in ", `
package game

move :: proc() -> (mo<|>ved: bool) {
	count := 1
	return
}
`)
	expect_refused_rename(t, "South", "already declared in ", `
package game

Direction :: enum { No<|>rth, South }
`)
	expect_refused_rename(t, "outer", "already declared in ", `
package game

main :: proc() {
	outer: for { in<|>ner: for { break inner } }
}
`)
	expect_refused_rename(t, "os", "already declared in ", `
package game

import "core:os"
import "core:str<|>ings"
`)
	expect_refused_rename(t, "strings", "already declared in ", `
=== game/player.odin
package game

pla<|>yer: int
=== game/world.odin
package game

import "core:strings"
`)
}

@(test)
rename_refuses_a_field_that_meets_another_through_using :: proc(t: ^testing.T) {
	expect_refused_rename(t, "name", "already declared in ", `
package game

Point :: struct { <|>x: int }
Player :: struct { using position: Point, name: string }
`)
	expect_refused_rename(t, "name", "already declared in ", `
=== game/point.odin
package game

Point :: struct { <|>x: int }
Place :: struct { using point: Point }
=== main.odin
package main

import "game"

Named :: struct { name: string }
Player :: struct { using place: ^game.Place, using named: Named }
`)
}

@(test)
rename_refuses_a_name_that_would_hide_another :: proc(t: ^testing.T) {
	expect_refused_rename(t, "score", "would be hidden", `
package game

score := 1
main :: proc() { co<|>unt := 1; _ = count }
`)
	expect_refused_rename(t, "len", "would hide the builtin", `
package game

main :: proc() { co<|>unt := 1; _ = count }
`)
	expect_refused_rename(t, "score", "would be hidden", `
package game

main :: proc() {
	score := 1
	{
		co<|>unt := 2
	}
}
`)
}

@(test)
rename_refuses_a_name_that_is_captured_where_it_is_used :: proc(t: ^testing.T) {
	expect_refused_rename(t, "score", "would mean something else in ", `
package game

main :: proc() {
	co<|>unt := 1
	{
		score := 2
		_ = count
	}
}
`)
	expect_refused_rename(t, "points", "would mean something else in ", `
=== game/score.odin
package game

sc<|>ore := 1
=== game/player.odin
package game

add :: proc(points: int) -> int { return score + points }
`)
	expect_refused_rename(t, "name", "would mean something else", `
package game

Point :: struct { <|>x: int }

name := "a"
main :: proc() {
	point: Point
	using point
	_ = name
}
`)
}

@(test)
rename_allows_a_name_that_is_hidden_elsewhere :: proc(t: ^testing.T) {
	expect_rename(t, "points", `
 package game

-sc<|>ore := 1
+points := 1
 add :: proc(points: int) -> int { return points }
-main :: proc() { score += 1 }
+main :: proc() { points += 1 }
`)
}

@(test)
rename_refuses_names_it_does_not_own :: proc(t: ^testing.T) {
	expect_no_rename_here(t, "is declared in a library", `
package game

import "core:strings"

builder: strings.Buil<|>der
`)
	expect_no_rename_here(t, "\"int\" is built into the language", `
package game

width: in<|>t
`)
	expect_no_rename_here(t, "built into the language", `
package game

size := le<|>n("a")
`)
	expect_no_rename_here(t, "built into the language", `
package game

size: in<|>t
`)
	expect_no_rename_here(t, "the program starts in", `
package game

ma<|>in :: proc() {}
`)
	expect_no_rename_here(t, "no name here", `
package game

size := 1<|>2
`)
	expect_no_rename_here(t, "is unknown", `
package game

size := miss<|>ing
`)
	expect_refused_rename(t, "Text", "is declared in a library", `
package game

import "core:strings"

builder: strings.Buil<|>der
`)
}

@(test)
rename_refuses_when_usages_may_hide :: proc(t: ^testing.T) {
	expect_refused_rename(t, "Hero", "a syntax error in game/world.odin:3", `
=== game/player.odin
package game

Pla<|>yer :: struct {}
=== game/world.odin
package game

world :: proc( { player: Player }
`)
	expect_refused_rename(t, "horizontal", "it is unknown whether", `
package game

Point :: struct { <|>x: int }

first :: proc(point: $T) -> int { return point.x }
`)
}

@(test)
rename_of_a_local_ignores_errors_elsewhere :: proc(t: ^testing.T) {
	expect_rename(t, "total", `
 package game

-first :: proc() { co<|>unt := 1; _ = count }
+first :: proc() { total := 1; _ = total }
 second :: proc() { a := }
`)
}

@(test)
rename_is_prepared_with_the_name_under_the_cursor :: proc(t: ^testing.T) {
	expect_prepared_rename(t, "count", `
package game

main :: proc() { count := 1; _ = <ref|co<|>unt|> }
`)
	expect_prepared_rename(t, "strings", `
package game

import "core:<ref|str<|>ings|>"
`)
	expect_prepared_rename(t, "game", `
package <ref|ga<|>me|>
`)
}

@(test)
rename_names_the_versions_it_was_made_for :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	files, _ := testkit.parse_project(`
=== game/player.odin
package game

Player :: struct {}
=== game/world.odin
package game

player: Player
`)
	options := testkit.with_index(testkit.default_options())
	options.odin_root = testkit.fixture_root()
	options.versions_edits = true
	client := testkit.start_in_process_server(t, files, options)
	defer testkit.disconnect(client)
	testkit.wait_for_index(client)
	main := files[0]
	testkit.change_document(client, main.path, strings.concatenate({main.source.text, "\nold: Player\n"}))
	params := lsp.Rename_Params{{testkit.uri_in(client, main.path)}, testkit.position_in(client, main.source.text, strings.index(main.source.text, "Player")), "Hero"}
	edit, _ := testkit.request_result(client, "textDocument/rename", params, lsp.Workspace_Edit)
	testing.expect_value(t, len(edit.changes), 0)
	if testing.expect_value(t, len(edit.document_changes), 2) {
		testing.expect_value(t, edit.document_changes[0].text_document.version, 2)
		testing.expect_value(t, len(edit.document_changes[0].edits), 2)
		testing.expect_value(t, edit.document_changes[1].text_document.version, nil)
		testing.expect_value(t, len(edit.document_changes[1].edits), 1)
	}
}

@(test)
rename_of_a_field_ignores_arguments_of_builtin_procedures :: proc(t: ^testing.T) {
	expect_rename(t, "weight", `
 package game

-Point :: struct { <|>w: f32 }
+Point :: struct { weight: f32 }

 main :: proc() { rotation := quaternion(w=1, x=0, y=0, z=0) }
`)
}

@(test)
rename_of_another_name_for_a_builtin :: proc(t: ^testing.T) {
	expect_rename(t, "count_of", `
 package game

-size_<|>of_list :: len
-size := size_of_list("a")
+count_of :: len
+size := count_of("a")
`)
}

@(test)
rename_of_a_foreign_library_may_take_the_name_from_another_file :: proc(t: ^testing.T) {
	expect_rename(t, "lib", `
=== game/sound.odin
 package game

-foreign import so<|>und "system:sound"
-foreign sound {
+foreign import lib "system:sound"
+foreign lib {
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

@(private = "file")
EXCLUDING :: `
=== ravenls.json5
{"exclude": ["build"]}`

@(test)
rename_is_refused_when_an_excluded_folder_uses_the_name :: proc(t: ^testing.T) {
	expect_refused_rename(t, "size", "\"area\" is used in build/report/report.odin:5, in a folder that the project excludes", EXCLUDING + `
=== shapes/shapes.odin
package shapes

ar<|>ea :: proc() {}
=== build/report/report.odin
package report

import "../../shapes"

report :: proc() { shapes.area() }
`)
	expect_refused_rename(t, "size", "in a folder that the project excludes", EXCLUDING + `
=== shapes/shapes.odin
package shapes

Shape :: struct { ar<|>ea: int }
=== build/first/first.odin
package first

import "../second"

show :: proc() { print(second.shape().area) }
=== build/second/second.odin
package second

import "../../shapes"

shape :: proc() -> shapes.Shape { return {} }
`)
	expect_refused_rename(t, "forms", "in a folder that the project excludes", EXCLUDING + `
=== shapes/shapes.odin
package sha<|>pes
=== build/report/report.odin
package report

import "../../shapes"
`)
}

@(test)
rename_ignores_excluded_folders_that_cannot_use_the_name :: proc(t: ^testing.T) {
	expect_rename(t, "size", `
=== ravenls.json5
 {"exclude": ["build"]}
=== shapes/shapes.odin
 package shapes

-Shape :: struct { ar<|>ea: int }
+Shape :: struct { size: int }
=== build/copies/copies.odin
 package copies

 import "missing"

 show :: proc() { print(missing.shape().area) }
`)
}

@(test)
rename_is_refused_when_unknown_names_could_hide_the_name :: proc(t: ^testing.T) {
	expect_refused_rename(t, "total", "it is unknown whether \"count\" in main.odin:7 is this one", `
package game

main :: proc() {
	co<|>unt := 1
	{
		using missing
		_ = count
	}
}
`)
	expect_rename(t, "total", `
 package game

 Known :: struct { size: int }

 main :: proc(using known: Known) {
-	co<|>unt := 1
+	total := 1
 	{
-		_ = count
+		_ = total
 		using missing
 	}
 }
`)
}

@(test)
rename_does_not_give_a_name_and_a_label_the_same_name :: proc(t: ^testing.T) {
	expect_refused_rename(t, "outer", `"outer" would mean something else in main.odin:6`, `
package game

lim<|>it := 7

main :: proc() {
	outer: for { _ = limit; break outer }
}
`)
	expect_refused_rename(t, "i", `"i" is already declared in main.odin:4`, `
package game

main :: proc() {
	ou<|>ter: for i in 0 ..< 3 { _ = i }
}
`)
	expect_refused_rename(t, "outer", `"outer" is already declared in main.odin:4 and would be hidden`, `
package game

main :: proc() {
	outer: for {
		cou<|>nt := 1
		_ = count
		for { break outer }
	}
}
`)
	expect_refused_rename(t, "outer", `"outer" is already declared in main.odin:4`, `
package game

main :: proc() {
	outer: {
		cou<|>nt := 1
		_ = count
	}
}
`)
}

@(test)
rename_does_not_give_a_type_parameter_the_name_of_its_neighbours :: proc(t: ^testing.T) {
	expect_refused_rename(t, "used", `"used" is already declared in main.odin:3`, `
package game

Pool :: struct($<|>N: int) { items: [N]int, used: int }
`)
	expect_refused_rename(t, "N", `"N" is already declared in main.odin:3`, `
package game

Pool :: struct($N: int) { items: [N]int, us<|>ed: int }
`)
	expect_refused_rename(t, "call", `"call" is already declared in main.odin:3`, `
package game

each :: proc(call: proc(x: $<|>T)) {}
`)
}

@(test)
rename_keeps_the_names_in_a_signature_and_a_struct :: proc(t: ^testing.T) {
	expect_refused_rename(t, "data", `"data" would mean something else in main.odin:5`, `
package game

Hea<|>der :: struct { cells: [16]u8 }

encode :: proc(data: u8) -> [size_of(Header)]u8 { return {} }
`)
	expect_refused_rename(t, "value", `"value" would mean something else in main.odin:4`, `
package game

No<|>de :: struct { data: int }
List :: struct { value: int, next: ^Node }
`)
	expect_rename(t, "entity", `
 package game

-Ent<|>ity :: struct { hp: int }
+entity :: struct { hp: int }
 
-hurt :: proc(entity: ^Entity) {}
+hurt :: proc(entity: ^entity) {}
`)
}

@(test)
rename_reaches_declarations_of_other_targets_with_another_visibility :: proc(t: ^testing.T) {
	expect_rename(t, "stop", `
=== ravenls.json5
 {"target": "darwin_arm64"}
=== game/halt_darwin.odin
 package game

-ha<|>lt :: proc() {}
+stop :: proc() {}
=== game/halt_linux.odin
 #+private
 package game

-halt :: proc() {}
+stop :: proc() {}
=== game/halt_windows.odin
 package game

-@(private) halt :: proc() {}
+@(private) stop :: proc() {}
=== main.odin
 package main

 import "game"

 main :: proc() {
-	game.halt()
+	game.stop()
 }
`)
	expect_rename(t, "stop", `
=== ravenls.json5
 {"target": "darwin_arm64"}
=== game/halt_darwin.odin
 package game

-halt :: proc() {}
+stop :: proc() {}
=== game/halt_linux.odin
 package game

-@(private) ha<|>lt :: proc() {}
+@(private) stop :: proc() {}
=== main.odin
 package main

 import "game"

 main :: proc() {
-	game.halt()
+	game.stop()
 }
`)
	expect_rename(t, "stop", `
=== ravenls.json5
 {"target": "darwin_arm64"}
=== halt_darwin.odin
 package main

-@(private = "file") ha<|>lt :: proc() {}
-go :: proc() { halt() }
+@(private = "file") stop :: proc() {}
+go :: proc() { stop() }
=== halt_linux.odin
 package main

 @(private = "file") halt :: proc() {}
 go :: proc() { halt() }
`)
}

@(test)
rename_reaches_members_that_other_targets_declare_in_another_place :: proc(t: ^testing.T) {
	expect_rename(t, "number", `
=== ravenls.json5
 {"target": "darwin_arm64"}
=== handle_darwin.odin
 package main

-Handle :: struct { val: int, inner: struct { val: int } }
+Handle :: struct { number: int, inner: struct { val: int } }
=== handle_linux.odin
 package main

-Handle :: struct { using _: struct { val: int }, inner: struct { val: int } }
+Handle :: struct { using _: struct { number: int }, inner: struct { val: int } }
=== main.odin
 package main

 main :: proc() {
 	handle: Handle
-	handle.v<|>al = handle.inner.val
+	handle.number = handle.inner.val
 }
`)
}

@(test)
rename_refuses_a_name_that_is_another_one_for_other_targets :: proc(t: ^testing.T) {
	expect_refused_rename(t, "number", `"val" in main.odin:5 is something else for linux_amd64`, `
=== ravenls.json5
{"target": "darwin_arm64"}
=== handle_darwin.odin
package main

Handle :: struct { val: int }
=== handle_linux.odin
package main

Handle :: Other
Other :: struct { val: int }
=== main.odin
package main

main :: proc() {
	handle: Handle
	handle.v<|>al = 1
}
`)
	expect_refused_rename(t, "number", `"val" in main.odin:5 is this one only for linux_amd64`, `
=== ravenls.json5
{"target": "darwin_arm64"}
=== handle_darwin.odin
package main

Handle :: struct { val: int }
=== handle_linux.odin
package main

Handle :: Other
Other :: struct { v<|>al: int }
=== main.odin
package main

main :: proc() {
	handle: Handle
	handle.val = 1
}
`)
	expect_refused_rename(t, "status", `"code" in main.odin:3 is something else for linux_amd64`, `
=== ravenls.json5
{"target": "darwin_arm64"}
=== halt_darwin.odin
package main

halt :: proc(co<|>de: int) {}
=== halt_linux.odin
package main

halt :: _halt
_halt :: proc(code: int) {}
=== main.odin
package main

main :: proc() { halt(code = 1) }
`)
}

@(test)
rename_is_refused_when_a_collection_outside_the_workspace_uses_the_name :: proc(t: ^testing.T) {
	expect_refused_rename(t, "size", "report/report.odin:5, in a collection outside of the workspace", `
=== game/ravenls.json5
{"collections": {"game": ".", "shared": "../shared"}}
=== game/shapes/shapes.odin
package shapes

ar<|>ea :: proc() {}
=== shared/report/report.odin
package report

import "game:shapes"

report :: proc() { shapes.area() }
`)
}

@(private = "file")
TWO_PACKAGES :: `
=== shapes/shapes.odin
package sha<|>pes
=== tools/tools.odin
package tools

import "deep"
=== tools/deep/deep.odin
package deep
`

@(test)
rename_of_a_package_to_the_name_of_another_one_in_the_program :: proc(t: ^testing.T) {
	expect_refused_rename(t, "deep", "the package in tools/deep is already named \"deep\", and a program needs different names", TWO_PACKAGES + `
=== main.odin
package main

import "shapes"
import "tools"
`)
	expect_refused_rename(t, "main", "is already named \"main\"", TWO_PACKAGES + `
=== main.odin
package main

import "shapes"
`)
	expect_refused_rename(t, "fmt", "is already named \"fmt\"", TWO_PACKAGES + `
=== main.odin
package main

import "core:fmt"
import "shapes"
`)
	expect_rename(t, "tools", `
=== shapes/shapes.odin
-package sha<|>pes
+package tools
=== tools/tools.odin
 package tools
=== main.odin
 package main

 import "shapes"
=== other/other.odin
 package other

 import "../tools"
`)
}

@(test)
rename_is_refused_when_the_declaration_sets_a_part_of_its_linker_name :: proc(t: ^testing.T) {
	expect_refused_rename(t, "begin", "has no place for a link_name", `
package game

@(export, link_prefix = "my_")
sta<|>rt :: proc "c" () {}
`)
	expect_refused_rename(t, "write_text", "has no place for a link_name", `
package game

foreign import lib "lib.a"

foreign lib {
	@(link_suffix = "_text")
	pu<|>ts :: proc(text: cstring) -> i32 ---
}
`)
}

@(test)
rename_keeps_identical_struct_types_identical :: proc(t: ^testing.T) {
	expect_refused_rename(t, "size", "the struct in main.odin:4 would no longer be the same type", `
package game

first: struct { ar<|>ea: int }
second: struct { area: int }

main :: proc() { first = second }
`)
	expect_rename(t, "size", `
 package game

-first: struct { ar<|>ea: int }
+first: struct { size: int }
 second: struct { area, width: int }
 Third :: struct { area: int }

-main :: proc() { first.area = second.area }
+main :: proc() { first.size = second.area }
`)
	for same in ([]string {
		"first: struct { ar<|>ea: int }\nsecond: struct { area: Also_Int }\nAlso_Int :: int",
		"first: struct { ar<|>ea: int \"kept\" }\nsecond: struct { area: int `kept` }",
		"first: struct #align(16) { ar<|>ea: int }\nsecond: struct { area: int }",
		"first: struct { ar<|>ea: int }\nholds :: proc(value: $T) { second: struct { area: T } }",
		"first: struct { inner: struct { x: []^int }, ar<|>ea: map[string][4]u8 }\nsecond: struct { inner: struct { x: []^int }, area: map[string][2 + 2]byte }",
	}) {
		expect_refused_rename(t, "size", "would no longer be the same type", strings.concatenate({"\npackage game\n\n", same, "\n"}, context.temp_allocator))
	}
}

@(test)
rename_of_a_field_leaves_anonymous_structs_of_other_types_alone :: proc(t: ^testing.T) {
	expect_rename(t, "size", `
 package game

 Meters :: distinct int

-first: struct { ar<|>ea: int, name: string }
+first: struct { size: int, name: string }
 by_type: struct { area: f64, name: string }
 distinct_type: struct { area: Meters, name: string }
 pointed_to: struct { area: int, name: ^string }
 nested: struct { area: struct { x: int }, name: string }
 order: struct { name: string, area: int }
 packed: struct #packed { area: int, name: string }
 raw: struct #raw_union { area: int, name: string }
 complete: struct #all_or_none { area: int, name: string }
 tagged: struct { area: int "kept", name: string }
 used: struct { using area: Vector, name: string }
 subtype: struct { #subtype area: Vector, name: string }
 Vector :: struct { x: int }
`)
}

@(test)
rename_adds_the_linker_name_with_the_line_ends_of_the_file :: proc(t: ^testing.T) {
	expect_rename(t, "begin", "\n package game\r\n \r\n @(export)\r\n-sta<|>rt :: proc \"c\" () {}\r\n+@(link_name=\"start\")\r\n+begin :: proc \"c\" () {}\r\n")
}

@(test)
rename_waits_for_the_index :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for source in ([]string{"package game\n\nst<|>art :: proc() {}\n", "package game\n\nPoint :: struct { le<|>ft: int }\n", "package game\n\nimport sh<|>apes \"shapes\"\n"}) {
		client := connect(t, source, testkit.default_options())
		defer testkit.disconnect(client)
		files, _ := testkit.parse_project(source)
		code := files[0].source
		testkit.open_document(client, "main.odin", code.text)
		params := lsp.Rename_Params{{testkit.uri_in(client, "main.odin")}, testkit.position_in(client, code.text, code.cursor.?), "begin"}
		answer, _ := testkit.wait_for_answer(client, testkit.send_request(client, "textDocument/rename", params))
		testing.expectf(t, strings.contains(answer.error, "the workspace is still being indexed"), "the rename is answered with %q", answer.error if answer.error != "" else answer.result)
	}
}

@(test)
rename_refuses_the_names_of_the_compilers_packages :: proc(t: ^testing.T) {
	for name in ([]string{"runtime", "builtin", "intrinsics"}) {
		expect_refused_rename(t, name, "is a name of the compiler's own packages", "package ga<|>me\n")
	}
}

@(test)
rename_of_a_procedure_by_the_name_of_its_method_is_refused :: proc(t: ^testing.T) {
	expect_no_rename_here(t, "\"press\" is another name of \"button_press\", which can only be renamed where it is declared", `
package game

@(objc_class = "Button")
Button :: struct {}

@(objc_type = Button, objc_name = "press")
button_press :: proc(self: ^Button) {}

main :: proc() {
	button: ^Button
	button->pr<|>ess()
}
`)
}

@(test)
rename_refuses_a_field_that_meets_another_through_the_alias_of_its_struct :: proc(t: ^testing.T) {
	expect_refused_rename(t, "size", "\"size\" is already declared in main.odin:6", `
package game

Shape :: struct { ar<|>ea: int }
Form :: Shape
House :: struct {
	size: int,
	using form: Form,
}
`)
}

@(test)
rename_refuses_when_a_body_that_is_not_open_has_a_syntax_error :: proc(t: ^testing.T) {
	expect_refused_rename(t, "begin", "a syntax error in other.odin:4 may hide usages", `
=== main.odin
package game

st<|>art :: proc() {}
=== other.odin
package game

other :: proc() {
	start(]
}
`)
}

@(test)
rename_refuses_when_a_name_without_a_meaning_could_be_this_one :: proc(t: ^testing.T) {
	expect_refused_rename(t, "Red", "it is unknown whether \"Blue\" in main.odin:5 is this one", `
package game

Color :: enum { Bl<|>ue }

color := missing(.Blue)
`)
	expect_refused_rename(t, "begin", "it is unknown whether \"start\" in main.odin:7 is this one", `
package game

st<|>art :: proc() {}

main :: proc() {
	using missing
	start()
}
`)
	expect_refused_rename(t, "begin", "it is unknown whether \"start\" in main.odin:7 is this one", `
=== main.odin
package main

import "game"

main :: proc() {
	game.start()
	missing.start()
}
=== game/game.odin
package game

st<|>art :: proc() {}
`)
	expect_refused_rename(t, "begin", "it is unknown whether \"start\" in main.odin:3 is this one", `
=== main.odin
package game

main :: proc() { start() }
=== start_orca.odin
package game

st<|>art :: proc() {}
`)
}

@(test)
rename_changes_files_of_an_excluded_folder_that_are_open :: proc(t: ^testing.T) {
	expect_rename(t, "size", `
=== ravenls.json5
 {"exclude": ["build"]}
=== shapes/shapes.odin
 package shapes

-area :: proc() {}
+size :: proc() {}
=== build/report.odin
 package report

 import "../shapes"

-report :: proc() { shapes.ar<|>ea() }
+report :: proc() { shapes.size() }
`)
}

@(test)
rename_does_not_give_the_name_of_a_type_switch_to_a_name_in_its_cases :: proc(t: ^testing.T) {
	SWITCH :: `
package game

main :: proc(value: union{int, string}) {
	switch fi<|>rst in value {
	case int:
		second := first
	case:
		{
			third := 1
		}
	}
}
`
	expect_refused_rename(t, "second", "\"second\" is already declared in main.odin:6", SWITCH)
	expect_rename(t, "third", `
 package game

 main :: proc(value: union{int, string}) {
-	switch fi<|>rst in value {
+	switch third in value {
 	case int:
-		second := first
+		second := third
 	case:
 		{
 			third := 1
 		}
 	}
 }
`)
}

@(test)
rename_refuses_a_name_that_another_target_already_uses_beside_it :: proc(t: ^testing.T) {
	expect_refused_rename(t, "size", "already declared in shape_orca.odin:5", `
=== shape.odin
#+build !orca
package game

Shape :: struct { ar<|>ea: int }
=== shape_orca.odin
package game

Shape :: struct {
	area: int,
	size: int,
}
`)
	expect_refused_rename(t, "size", "already declared in shape_orca.odin:3", `
=== shape.odin
#+build !orca
package game

measure :: proc(ar<|>ea: int) {}
=== shape_orca.odin
package game

measure :: proc(area, size: int) {}
=== main.odin
package game

main :: proc() { measure(area = 1) }
`)
	expect_refused_rename(t, "size", "\"size\" would mean something else in shape_orca.odin:5", `
=== shape.odin
#+build !orca
package game

measure :: proc(ar<|>ea: int) {}
=== shape_orca.odin
package game

measure :: proc(area: int) {
	size := 1
	print(size, area)
}
`)
}

@(test)
rename_is_not_bothered_by_blank_constants_that_keep_a_name :: proc(t: ^testing.T) {
	expect_rename(t, "labor", `
 package game

-wo<|>rk :: proc() -> int { return 1 }
+labor :: proc() -> int { return 1 }
-_ :: work
+_ :: labor

 main :: proc() {
-	_ = work()
+	_ = labor()
 	for _ in 0 ..< 2 {}
 }
`)
	expect_rename(t, "labor", `
=== game/a.odin
 package game

-wo<|>rk :: proc() -> int { return 1 }
+labor :: proc() -> int { return 1 }

 main :: proc() {
-	_ = work()
+	_ = labor()
 }
=== game/b.odin
 package game

 import work "../tools"

 _ :: work
=== tools/tools.odin
 package tools

 sharpen :: proc() {}
`)
}

@(test)
rename_of_a_type_parameter_reaches_nested_procedures :: proc(t: ^testing.T) {
	expect_rename(t, "Count", `
 package game

-repeat :: proc($T: typeid, $K: int) -> [K]T {
+repeat :: proc($T: typeid, $Count: int) -> [Count]T {
-	inner :: proc(q: T, n := K) -> T { return q + T(n + <|>K) }
+	inner :: proc(q: T, n := Count) -> T { return q + T(n + Count) }
-	list: [K]T
+	list: [Count]T
 	list[0] = inner(4)
 	return list
 }
`)
}

@(test)
renaming_reaches_library_files_tagged_for_the_program :: proc(t: ^testing.T) {
	expect_rename(t, "heal", `
=== game/main.odin
 package game

 import "../lib"

 main :: proc() {
-	lib.he<|>lp()
+	lib.heal()
 }
=== lib/a.odin
 package lib

-help :: proc() {}
+heal :: proc() {}
=== lib/b.odin
 #+build-project-name game
 package lib

-twice :: proc() { help() }
+twice :: proc() { heal() }
`)
}

@(test)
renaming_at_a_declaration_in_a_tagged_library_file_reaches_the_program :: proc(t: ^testing.T) {
	expect_rename(t, "heal", `
=== game/main.odin
 package game

 import "../lib"

 main :: proc() {
-	lib.help()
+	lib.heal()
 }
=== lib/a.odin
 package lib

 other :: 1
=== lib/b.odin
 #+build-project-name game
 package lib

-he<|>lp :: proc() {}
+heal :: proc() {}
`)
}

@(test)
rename_ignores_broken_files_that_cannot_see_the_symbol :: proc(t: ^testing.T) {
	expect_rename(t, "restore", `
=== game/player.odin
 package game

-he<|>al :: proc() {}
+restore :: proc() {}
=== tools/broken.odin
 package tools

 heal :: proc( {
`)
}

@(test)
rename_refuses_broken_files_that_can_see_the_symbol :: proc(t: ^testing.T) {
	expect_refused_rename(t, "restore", "a syntax error in tools/broken.odin", `
=== game/player.odin
package game

he<|>al :: proc() {}
=== tools/broken.odin
package tools

broken := )

import "../game"

main :: proc() { game.heal() }
`)
}

@(test)
rename_of_a_field_still_sees_generic_code_that_never_imports_its_type :: proc(t: ^testing.T) {
	expect_refused_rename(t, "extent", "depends on a type parameter", `
=== shapes/shapes.odin
package shapes

Shape :: struct { si<|>ze: int }
=== measure/measure.odin
package measure

measure :: proc(thing: $T) -> int { return thing.size }
=== app/app.odin
package app

import "../measure"
import "../shapes"

main :: proc() { _ = measure.measure(shapes.Shape{}) }
`)
}
