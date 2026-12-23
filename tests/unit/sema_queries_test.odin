package unit_tests

import "../../src/cancellation"
import "../../src/sema"
import "../../src/snapshot"
import "../../src/syntax"
import "../testkit"
import "core:slice"
import "core:strings"
import "core:testing"

@(private = "file")
Example :: struct {
	resolver:  ^testkit.Resolver,
	file:      ^syntax.File,
	cursor:    int,
	directory: string,
}

@(private = "file")
open_example :: proc(source: string) -> Example {
	files, _ := testkit.parse_project(source)
	directory := testkit.create_directory(files)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	resolver := testkit.open_resolver(directory)
	file := snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, files[0].path))
	return {resolver, file, files[0].source.cursor.? or_else 0, directory}
}

@(private = "file")
close_example :: proc(example: Example) {
	testkit.close_resolver(example.resolver)
	testkit.remove_directory(example.directory)
}

@(private = "file")
expect_names :: proc(t: ^testing.T, actual: []string, expected: []string, loc := #caller_location) {
	testing.expectf(t, slice.equal(actual, expected), "expected %q, got %q", expected, actual, loc = loc)
}

@(test)
visible_names_know_where_they_come_from :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	example := open_example(`
=== main.odin
#+feature using-stmt
package game

import "core:strings"

Entity :: struct { health: int }
speed := 1

move :: proc(using entity: Entity, speed: f32) {
	early := 1
	{
		<|>
		late := 2
	}
}
=== other.odin
package game

helper :: proc() {}
@(private = "file")
hidden :: 1
`)
	defer close_example(example)

	described := make([dynamic]string)
	for name in sema.visible_names(&example.resolver.session, example.file, example.cursor) {
		if name.origin != .Universe {
			append(&described, strings.concatenate({sema.text_of_origin(name.origin), " ", name.symbol.name}))
		}
	}
	slice.sort(described[:])
	expect_names(
		t,
		described[:],
		{"File strings", "Local early", "Local entity", "Local speed", "Package Entity", "Package helper", "Package move", "Using health"},
	)
}

@(test)
members_of_a_type_include_what_using_brings_in :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	example := open_example(`
package game

Vector :: struct { x, y: f32 }
Entity :: struct { using position: Vector, name: string, x: int }

main :: proc(entity: ^Entity) {
	ent<|>ity
}
`)
	defer close_example(example)
	session := &example.resolver.session
	type := sema.type_of(session, sema.symbol_at(session, example.file, example.cursor))
	described := make([dynamic]string)
	for member in sema.members_of(session, type) {
		path := make([dynamic]string)
		for step in member.path {
			append(&path, step.name)
		}
		append(&path, member.symbol.name)
		append(&described, strings.concatenate({strings.join(path[:], "."), ": ", sema.text_of_type(session, sema.type_of(session, member.symbol))}))
	}
	expect_names(t, described[:], {"position: Vector", "name: string", "x: int", "position.y: f32"})
}

@(test)
calls_know_the_argument_under_the_cursor :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	example := open_example(`
package game

Direction :: enum { North, South }
move :: proc(steps: int, direction: Direction, rest: ..f32) {}

main :: proc() {
	move(1, <|>)
}
`)
	defer close_example(example)
	session := &example.resolver.session
	call := sema.call_at(session, example.file, example.cursor)
	testing.expect_value(t, call.argument, 1)
	testing.expect_value(t, len(call.candidates), 1)
	testing.expect_value(t, sema.text_of_type(session, sema.expected_type_at(session, example.file, example.cursor)), "Direction")
}

@(test)
expected_types_are_known_before_anything_is_typed :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Direction :: enum { North, South }
Entity :: struct { facing: Direction, health: f32 }

turn :: proc(direction: Direction) -> Direction {
	{ a: Direction = <expects: Direction||> }
	entity: Entity
	{ entity.health = <expects: f32||> }
	turn(<expects: Direction||>)
	b := Entity{facing = <expects: Direction||>}
	c := Entity{.North, <expects: f32||>}
	if direction == <expects: Direction||> {}
	switch direction {
	case <expects: Direction||>:
	}
	return <expects: Direction||>
}
`)
}

@(test)
named_arguments_expect_the_type_of_their_own_parameter :: proc(t: ^testing.T) {
	expect_resolution(t, `
package game

Direction :: enum { North, South }

turn :: proc(amount: int, direction: Direction, speed: f32) {}

main :: proc() {
	north := Direction.North
	turn(direction = <expects: Direction|north|>, amount = 1, speed = 2)
	turn(speed = <expects: f32||>, amount = 1, direction = north)
	turn(1, speed = <expects: f32||>, direction = north)
	turn(1, <expects: Direction|north|>, 2)
}
`)
}

@(test)
only_the_name_of_an_ambiguous_call_has_several_meanings :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	example := open_example(`
=== main.odin
package game

pick_a :: proc(run: rawptr, a: int = 0) {}
pick_b :: proc(run: rawptr, b: string = "") {}
pick :: proc{pick_a, pick_b}
other :: proc{pick_a, pick_b}

main :: proc() {
	pick(other)
	pick(nil)
}
`)
	defer close_example(example)
	session := &example.resolver.session
	meaning_count :: proc(session: ^sema.Session, example: Example, line, name: string) -> int {
		start := strings.index(example.file.text, line)
		return len(sema.meanings_at(session, example.file, start + strings.index(line, name)))
	}
	testing.expect_value(t, meaning_count(session, example, "pick(nil)", "pick"), 2)
	testing.expect_value(t, meaning_count(session, example, "pick(other)", "pick"), 2)
	testing.expect_value(t, meaning_count(session, example, "pick(other)", "other"), 1)
}

@(test)
vectors_offer_their_components :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	example := open_example(`
=== main.odin
package game

main :: proc() {
	position: [3]f32
	position.x = 1
	numbers: [5]f32
	numbers[0] = 1
}
`)
	defer close_example(example)
	session := &example.resolver.session
	member_names :: proc(session: ^sema.Session, example: Example, name: string) -> []string {
		names := make([dynamic]string)
		symbol := sema.symbol_at(session, example.file, strings.index(example.file.text, name))
		for member in sema.members_of(session, sema.type_of(session, symbol)) {
			append(&names, member.symbol.name)
			append(&names, sema.text_of_type(session, sema.type_of(session, member.symbol)))
		}
		return names[:]
	}
	expect_names(t, member_names(session, example, "position"), {"x", "f32", "y", "f32", "z", "f32", "r", "f32", "g", "f32", "b", "f32"})
	expect_names(t, member_names(session, example, "numbers"), {})
}

@(test)
cancelled_questions_leave_nothing_wrong_behind :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	example := open_example(`
package game

import "core:fmt"

Entity :: struct { health: int }

main :: proc() {
	entity: Entity
	fmt.println(entity.hea<|>lth)
}
`)
	defer close_example(example)
	resolver := example.resolver
	cancellation.cancel(&resolver.token)
	testing.expect(t, sema.symbol_at(&resolver.session, example.file, example.cursor) == nil)
	testkit.end_resolving(resolver)
	resolver.token = {}
	testkit.begin_resolving(resolver)
	symbol := sema.symbol_at(&resolver.session, example.file, example.cursor)
	testing.expect(t, symbol != nil && symbol.name == "health")
}
