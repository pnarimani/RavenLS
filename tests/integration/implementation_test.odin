package integration_tests

import "../testkit"
import "core:testing"

@(test)
implementations_list_literals_that_name_the_struct :: proc(t: ^testing.T) {
	testkit.expect_implementations(t, `
package game

Pla<|>yer :: struct { lives: int }

origin := <impl|Player|>{}
START :: <impl|Player|>{lives = 3}

main :: proc() {
	a := <impl|Player|>{}
	b := &<impl|Player|>{lives = 1}
	c := a
	d: ^Player
	e: []Player
	f: [dynamic]Player
	g: [2]Player
	h := new(Player)
	i := Player(a)
}
`)
}

@(test)
implementations_list_implied_literals :: proc(t: ^testing.T) {
	testkit.expect_implementations(t, `
=== main.odin
package game

main :: proc() {
	take(<impl|{|>lives = 1})
	world: World = {player = <impl|{|>}}
	world.player = <impl|{|>}
	list := []Pla<|>yer{<impl|{|>}, <impl|{|>}}
	maybe: Opt(Player) = <impl|{|>lives = 2}
	nothing: Opt(Player) = {}
	append_to(&list, <impl|{|>})
}
=== types.odin
package game

Player :: struct { lives: int }
World :: struct { player: Player }

Opt :: union($T: typeid) { T }

append_to :: proc(list: ^[]$E, value: E) {}
take :: proc(player: Player) {}
make_one :: proc() -> Player { return <impl|{|>} }
`)
}

@(test)
implementations_list_declarations_without_a_value :: proc(t: ^testing.T) {
	testkit.expect_implementations(t, `
package game

Pla<|>yer :: struct { lives: int }
Bar :: struct { player: Player }

<impl|global|>: Player

one :: proc() -> (<impl|first|>, <impl|second|>: Player) { return }
two :: proc(parameter: Player) -> Player { return parameter }
Callback :: proc() -> (result: Player)

foreign lib {
	outside: Player
}

main :: proc() {
	<impl|a|>: Player
	<impl|b|>, <impl|c|>: Player
	<impl|d|>: Player = ---
	e: Player = two(a)
	bar: Bar
}
`)
}

@(test)
implementations_treat_aliases_and_specializations_as_the_struct :: proc(t: ^testing.T) {
	testkit.expect_implementations(t, `
package game

Stack :: struct($T: typeid) { top: T }
Ints :: Stack(int)
Other :: distinct Stack(int)

main :: proc() {
	<impl|a|>: In<|>ts
	<impl|b|>: Stack(f32)
	c := <impl|Stack(int)|>{}
	d := <impl|Ints|>{}
	e: Other
}
`)
}

@(test)
implementations_reach_other_packages_and_systems :: proc(t: ^testing.T) {
	testkit.expect_implementations(t, `
=== main.odin
package game

import "ui"

main :: proc() {
	ui.show(<impl|{|>})
	panel := ui.make_window()
	window: ui.Holder
	window.window = <impl|{|>}
}
=== ui/ui.odin
package ui

Win<|>dow :: struct { width: int }
Holder :: struct { window: Window }

show :: proc(window: Window) {}
make_window :: proc() -> Window { return <impl|{|>} }
=== ui/ui_windows.odin
package ui

open :: proc() {
	<impl|window|>: Window
}
`)
}

@(test)
implementations_of_a_private_struct_reach_the_files_that_cannot_name_it :: proc(t: ^testing.T) {
	testkit.expect_implementations(t, `
=== main.odin
package game

main :: proc() {
	take(<impl|{|>})
}
=== types.odin
package game

@(private = "file")
Sec<|>ret :: struct { code: int }

take :: proc(secret: Secret) {}
`)
}

@(test)
implementations_of_a_local_struct_stay_in_its_procedure :: proc(t: ^testing.T) {
	testkit.expect_implementations(t, `
package game

main :: proc() {
	Pair :: struct { a, b: int }
	<impl|pair|>: Pa<|>ir
}

other :: proc() {
	Pair :: struct { a: int }
	pair: Pair
}
`)
}

@(test)
implementations_are_only_listed_for_structs :: proc(t: ^testing.T) {
	testkit.expect_no_implementations(t, `
package game

Kind :: union { int }

main :: proc() {
	kind: Ki<|>nd
}
`)
	testkit.expect_no_implementations(t, `
package game

Player :: struct {}

main :: proc() {
	pla<|>yer: Player
}
`)
}

@(private = "file")
BEFORE_THE_EDIT :: `
=== main.odin
package game

main :: proc() {}
=== player.odin
package game

Pla<|>yer :: struct {}
`

@(private = "file")
AFTER_THE_EDIT :: `
=== main.odin
package game

main :: proc() { <impl|player|>: Player }
=== player.odin
package game

Pla<|>yer :: struct {}
`

@(test)
implementations_see_unsaved_edits :: proc(t: ^testing.T) {
	client := testkit.start_indexed_server(t, BEFORE_THE_EDIT)
	defer testkit.disconnect(client)
	testkit.type_in_editor(client, `
=== main.odin
 package game
 
-main :: proc() {}
+main :: proc() { player: Player }
`)
	testkit.expect_implementations(client, AFTER_THE_EDIT)
}
