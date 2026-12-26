package unit_tests

import "../testkit"
import "core:testing"

expect_readonly_pointers :: testkit.expect_readonly_pointers
expect_no_readonly_pointers :: testkit.expect_no_readonly_pointers

@(test)
a_pointer_that_is_only_read_is_reported :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
}

field :: proc(<warning: 'player' is only read, so it can be passed as 'Player'|player: ^Player|>) -> int {
	return player.health
}

whole :: proc(<warning: passed as 'Player'|player: ^Player|>) -> Player {
	copied := player^
	copied.health = 1
	return player^
}

by_value :: proc(<warning: passed as '[3]int'|values: ^[3]int|>) -> (total: int) {
	for value in values {
		total += value
	}
	for value in values^ {
		total += value
	}
	return total + len(values) + values[1] + values^[2]
}

ignored :: proc(<warning: passed as 'Player'|player: ^Player|>) {
}
`)
}

@(test)
every_way_of_reading_is_seen :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
package main

Shape :: union {
	int,
	f32,
}

Player :: struct {
	health:    int,
	shape:     Shape,
	scores:    map[int]int,
	inventory: [4]int,
}

take :: proc(value: int) {}

keys :: proc(<warning: passed as 'map[int]int'|scores: ^map[int]int|>) -> bool {
	for key in scores {
		take(key)
	}
	take(scores[0])
	return 1 in scores
}

shapes :: proc(<warning: passed as 'Shape'|shape: ^Shape|>) {
	switch value in shape {
	case int:
		take(value)
	case f32:
	}
}

parts :: proc(<warning: passed as 'Player'|player: ^Player|>) -> [4]int {
	switch value in player.shape {
	case int:
		take(value)
	case f32:
	}
	take(player.scores[0])
	take(player.inventory[1])
	take(len(player.inventory))
	_ = 2 in player.scores
	for key, value in player.scores {
		take(key + value)
	}
	for item in player.inventory {
		take(item)
	}
	return player.inventory
}
`)
}

@(test)
writes_keep_the_pointer :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
package main

Shape :: union {
	int,
	f32,
}

Vector :: struct {
	x, y: int,
}

Player :: struct {
	health:    int,
	position:  Vector,
	inventory: [4]int,
	scores:    map[int]int,
	shape:     Shape,
	grid:      [2][2]int,
}

whole :: proc(player: ^Player) {
	player^ = {}
}

field :: proc(player: ^Player) {
	player.health = 1
}

added :: proc(player: ^Player) {
	player.health += 1
}

nested :: proc(player: ^Player) {
	player.position.x = 1
}

dereferenced :: proc(player: ^Player) {
	(player^).health = 1
}

element :: proc(player: ^Player) {
	player.inventory[0] = 1
}

deeper :: proc(player: ^Player) {
	player.grid[0][1] = 1
}

entry :: proc(player: ^Player) {
	player.scores[0] = 1
}

several :: proc(player: ^Player) {
	health: int
	health, player.health = 1, 2
}

later :: proc(player: ^Player) {
	defer player.health = 0
}

array :: proc(values: ^[3]int) {
	values[0] = 1
}

swizzled :: proc(values: ^[3]int) {
	values.x = 1
}

entries :: proc(scores: ^map[int]int) {
	scores[1] = 2
}

referenced :: proc(values: ^[3]int) {
	for &value in values {
		value = 1
	}
}

referenced_part :: proc(player: ^Player) {
	for &value in player.inventory {
		value = 1
	}
}

switched :: proc(shape: ^Shape) {
	switch &value in shape {
	case int:
		value = 1
	case f32:
	}
}

switched_part :: proc(player: ^Player) {
	switch &value in player.shape {
	case int:
		value = 1
	case f32:
	}
}
`)
}

@(test)
taking_an_address_keeps_the_pointer :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
package main

Player :: struct {
	health:    int,
	inventory: [4]int,
	items:     [dynamic]int,
	scores:    map[int]int,
	shape:     union {int, f32},
}

use :: proc(value: ^int) {
	value^ = 0
}
read :: proc(values: []int) {}

field :: proc(player: ^Player) {
	use(&player.health)
}

element :: proc(player: ^Player) {
	use(&player.inventory[0])
}

appended :: proc(player: ^Player) {
	append(&player.items, 1)
}

removed :: proc(player: ^Player) {
	delete_key(&player.scores, 1)
}

sliced :: proc(player: ^Player) {
	read(player.inventory[:])
}

sliced_whole :: proc(values: ^[3]int) {
	read(values[:])
}

sliced_dereference :: proc(values: ^[3]int) {
	read(values^[1:])
}

asserted :: proc(player: ^Player) {
	use(&player.shape.(int))
}
`)
}

@(test)
passing_the_pointer_on_keeps_it :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
	other:  ^Player,
	greet:  proc(player: ^Player),
}

Team :: struct {
	captain: ^Player,
}

use :: proc(value: any) {}

passed :: proc(player: ^Player) {
	use(player)
}

returned :: proc(player: ^Player) -> ^Player {
	return player
}

stored :: proc(player: ^Player) -> Team {
	return Team{captain = player}
}

copied :: proc(player: ^Player) -> int {
	walker := player
	for walker != nil {
		walker = walker.other
	}
	return 0
}

optional :: proc(player: ^Player) -> int {
	if player == nil {
		return 0
	}
	return player.health
}

assigned :: proc(player: ^Player, team: ^Team) {
	team.captain = player
}

arrowed :: proc(player: ^Player) {
	player->greet()
}

chosen :: proc(player: ^Player, other: ^Player, first: bool) -> ^Player {
	return first ? player : other
}

appended :: proc(player: ^Player, players: ^[dynamic]^Player) {
	append(players, player)
}
`)
}

@(test)
a_write_to_something_else_counts_once_the_value_is_read_after_it :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
package main

Node :: struct {
	value:  int,
	next:   ^Node,
	slice:  []int,
	items:  [dynamic]int,
	many:   [^]int,
}

Held :: struct {
	using node: ^Node,
}

use :: proc(value: ^int) {
	value^ = 0
}

linked :: proc(<warning: passed as 'Node'|node: ^Node|>) {
	node.next.value = 1
}

dereferenced :: proc(<warning: passed as 'Node'|node: ^Node|>) {
	node.next^ = {}
}

sliced :: proc(<warning: passed as 'Node'|node: ^Node|>) {
	use(&node.slice[0])
}

pointed :: proc(<warning: passed as 'Node'|node: ^Node|>) {
	node.many[0] = node.value
}

through_using :: proc(<warning: passed as 'Held'|held: ^Held|>) {
	held.value = 1
}

linked_and_read :: proc(node: ^Node) -> int {
	node.next.value = 1
	return node.value
}

sliced_and_read :: proc(node: ^Node) -> int {
	use(&node.slice[0])
	return node.value
}

grown :: proc(node: ^Node) {
	for &item in node.items {
		item = 1
	}
}

elements :: proc(values: ^[]int) {
	values[0] = 1
	for &value in values {
		value = 1
	}
}
`)
}

@(test)
procedures_that_are_used_as_values_keep_their_signature :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
=== main.odin
package main

import "game"

Player :: struct {
	health: int,
}

assigned :: proc(player: ^Player) {}
passed :: proc(player: ^Player) {}
stored :: proc(player: ^Player) {}
aliased :: proc(<warning: passed as 'Player'|player: ^Player|>) {}
grouped :: proc(player: ^Player) {}

group :: proc{grouped}

other :: aliased

Table :: struct {
	call: proc(player: ^Player),
}

each :: proc(callback: proc(player: ^Player)) {}

main :: proc() {
	callback := assigned
	each(passed)
	table := Table{call = stored}
	chosen: proc(player: ^Player) = group
	game.visit(game.shared)
}
=== game/game.odin
package game

Enemy :: struct {
	health: int,
}

shared :: proc(enemy: ^Enemy) {}

visit :: proc(callback: proc(enemy: ^Enemy)) {}
`)
}

@(test)
procedures_that_are_only_called_are_reported :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
=== main.odin
package main

import "game"

group :: proc{grouped}

grouped :: proc(<warning: passed as 'game.Enemy'|enemy: ^game.Enemy|>) {}

main :: proc() {
	enemy: game.Enemy
	game.called(&enemy)
	grouped(&enemy)
	group(&enemy)
	#force_inline game.called(&enemy)
}
=== game/game.odin
package game

Enemy :: struct {
	health: int,
}

called :: proc(<warning: passed as 'Enemy'|enemy: ^Enemy|>) {}
`)
}

@(test)
signatures_that_are_fixed_from_outside_are_left_alone :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
}

c_call :: proc "c" (player: ^Player) {}

@(export)
exported :: proc(player: ^Player) {}

@(test)
tested :: proc(player: ^Player) {}

@(deferred_in = closed)
opened :: proc(player: ^Player) {}

closed :: proc(player: ^Player) {}

foreign _ {
	external :: proc(player: ^Player) ---
}

Call :: #type proc(player: ^Player)

typed: Call = proc(player: ^Player) {}

main :: proc() {
	each := proc(player: ^Player) {}
}
`)
}

@(test)
parameters_that_cannot_be_passed_by_value_are_left_alone :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
}

Opaque :: struct {}

Lock :: struct #no_copy {
	state: int,
}

Handle :: ^Player

optional :: proc(player: ^Player = nil) {}
opaque :: proc(handle: ^Opaque) {}
locked :: proc(lock: ^Lock) {}
raw :: proc(data: rawptr) {}
many :: proc(players: [^]Player) {}
alias :: proc(player: Handle) {}
any_type :: proc(value: ^$T) {}
generic :: proc(values: ^[$N]int) {}
of_type :: proc($T: typeid, value: ^T) {}
unnamed :: proc(_: ^Player) {}
brought :: proc(using player: ^Player) {
	health = 1
}
unknown :: proc(value: ^Missing) {}
`)
}

@(test)
unsure_code_is_not_reported :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
package main

Player :: struct {
	health:  int,
	missing: Missing,
}

unknown_field :: proc(player: ^Player) {
	player.nothing = 1
}

unknown_type :: proc(player: ^Player) {
	player.missing.value = 1
}

unknown_element :: proc(player: ^Player) {
	player.missing[0] = 1
}

other_branch :: proc(player: ^Player) {
	when ODIN_OS == .Freestanding {
		player.health = 1
	}
}
`)
	expect_no_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
}

half_typed :: proc(player: ^Player) {
	player.health =
}
`)
	expect_no_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
}

unclosed :: proc(player: ^Player) {
	if player.health > 0 {
}
`)
}

@(test)
several_parameters_are_judged_one_by_one :: proc(t: ^testing.T) {
	expect_readonly_pointers(t, `
package main

Player :: struct {
	health: int,
}

copy_health :: proc(to, <warning: passed as 'Player'|from|>: ^Player) {
	to.health = from.health
}

nested :: proc() {
	inner :: proc(<warning: passed as 'Player'|player: ^Player|>) -> int {
		return player.health
	}
}

shadowed :: proc(<warning: passed as 'Player'|player: ^Player|>) {
	{
		player := Player{}
		player.health = 1
	}
}
`)
}

@(test)
a_variant_that_needs_the_pointer_keeps_it_for_every_variant :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
package main

File :: struct {
	size: int,
}

when ODIN_OS == .Windows {
	flush :: proc(file: ^File) {
		file.size = 0
	}
} else {
	flush :: proc(other: ^File) {}
}
`)
	expect_readonly_pointers(t, `
package main

File :: struct {
	size: int,
}

when ODIN_OS == .Windows {
	flush :: proc(<warning: passed as 'File'|file: ^File|>) {}
} else {
	flush :: proc(<warning: passed as 'File'|file: ^File|>) {}
}
`)
}

@(test)
variants_in_other_files_and_shapes_are_compared_too :: proc(t: ^testing.T) {
	expect_no_readonly_pointers(t, `
=== io_linux.odin
package main

flush :: proc(<|>file: ^File) {}
=== io_windows.odin
package main

flush :: proc(file: ^File) {
	file.size = 0
}
=== main.odin
package main

File :: struct {
	size: int,
}
`)
	expect_no_readonly_pointers(t, `
package main

File :: struct {
	size: int,
}

when ODIN_OS == .Windows {
	flush :: proc(file: ^File) {}
} else {
	foreign import libc "system:c"

	foreign libc {
		flush :: proc(file: ^File) ---
	}
}
`)
	expect_no_readonly_pointers(t, `
package main

File :: struct {
	size: int,
}

reset :: proc(file: ^File) {
	file.size = 0
}

when ODIN_OS == .Windows {
	flush :: proc(file: ^File) {}
} else {
	flush :: reset
}
`)
}
