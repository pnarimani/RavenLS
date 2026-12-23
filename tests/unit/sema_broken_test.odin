package unit_tests

import "core:testing"

@(test)
half_typed_code_still_resolves_what_it_can :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Direction :: enum { North, South }
Entity :: struct { <def: health|health|>: int, facing: Direction }

broken :: proc(entity: ^Entity) {
	facing: Direction = .<expects: Direction||>
	<type: ^Entity|entity|>.
	x := <type: ^Entity|entity|>.<ref: health|health|>
	y := entity.<ref: health|health|> +
	if entity.<ref: health|health|>
}

after :: proc(entity: ^Entity) {
	entity.<ref: health|health|> = 2
	entity.facing = .
	unknown(entity.<ref: health|health|>, 
}
`)
}

@(test)
elements_of_a_literal_with_an_unknown_type_are_resolved :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Weapon :: struct { <def: damage|damage|>: int }
Entity :: struct { weapon: Weapon }

attack :: proc(entity: ^Entity) {
	a := Missing{strength = <type: Weapon|entity.weapon|>.}
	b := Missing{<type: Weapon|entity.weapon|>}
	c := Missing{<type: Context|context|>.}
	damage := 1
	e := Missing{<nothing|damage|> = damage}
	d := Missing{owner = Unknown{weapon = <type: Weapon|entity.weapon|>.<ref: damage|damage|>}}
}
`)
}

@(test)
cyclic_and_nonsensical_declarations_end :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

A :: B
B :: A
C :: struct { using c: C, x: int }
D :: struct { using e: ^E }
E :: struct { using d: ^D, <def|y|>: int }
F :: [len(f)]int
f: F
G :: enum { X = Y, Y = X }
H :: distinct H
I :: proc{I, J}
J :: proc{I}
K := L
L := K
M :: struct($T: typeid) { m: M(M(T)) }
when N { N :: true }

main :: proc() {
	a: A
	c: C
	c.<nothing|z|>
	e: E
	e.<ref|y|>
	e.<nothing|z|>
	<nothing|q|> = f[0]
	g := G.X
	h: H
	h.<nothing|x|>
	I(1)
	<nothing|n|> = K
	m: M(int)
	m.m.m.m.<nothing|z|>
	N
}
`)
}

@(test)
missing_packages_and_names_resolve_to_nothing :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

import "core:nothing"
import "strange:place"
import "missing"

main :: proc() {
	nothing.<nothing|x|>()
	place.<nothing|y|>()
	missing.<nothing|z|>()
	a: nothing.<nothing|T|>
	a.<nothing|b|>.<nothing|c|>
	<kind: Import|nothing|>
}
`)
}

@(test)
variables_in_place_of_constants_give_the_rest_of_the_type :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

fill :: proc($COUNT: int, value: $T) -> (T, [COUNT]T) { return value, {} }

main :: proc(count: int) {
	a, b := fill(count, "a")
	c, d := fill(count, "b")
	<type: string|a|>
	<type: string|c|>
}
`)
}

@(test)
a_condition_about_its_own_names_does_not_hide_them :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

main :: proc() {
	a := <ref: other|OTHER|>
	b := <ref: name|NAME|>
}

IS_MISSING :: !#defined(NAME)
when IS_MISSING {
	<def: other|OTHER|> :: 1
	<def: name|NAME|> :: 2
}
`)
}
