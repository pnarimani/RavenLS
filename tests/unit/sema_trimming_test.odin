package unit_tests

import "../../src/arenas"
import "../../src/files"
import "../../src/sema"
import "../../src/snapshot"
import "../../src/syntax"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
PROJECT :: `
=== main.odin
package game

import "render"
import text "core:strings"

Direction :: enum { North, South }
Entity :: struct($T: typeid) { health: T }

heal :: proc(target: ^Entity($T), amount: T) {
	before := target.health
	target.health += amount
	_ = before
	_ = Direction.South
	_ = render.WIDTH
	_ = text.trim
}
=== render/render.odin
package render

WIDTH :: 1
`

@(private = "file")
open_project :: proc() -> (^testkit.Resolver, string) {
	files, _ := testkit.parse_project(PROJECT)
	directory := testkit.create_directory(files)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	return testkit.open_resolver(directory), directory
}

@(private = "file")
main_file :: proc(resolver: ^testkit.Resolver) -> (^snapshot.Request_Files, string) {
	return &resolver.held, testkit.path_in(resolver.directory, "main.odin")
}

@(test)
trimming_a_session_gives_back_files_and_packages :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	resolver, directory := open_project()
	defer testkit.remove_directory(directory)
	defer testkit.close_resolver(resolver)
	files.limit(&resolver.store, 0)
	resolver.cache.budget = 0

	for _ in 0 ..< 2 {
		file := snapshot.hold_file(main_file(resolver))
		names := sema.names_in(&resolver.session, file)
		testing.expect(t, len(names) > 20)
		testing.expect(t, arenas.live_count(&resolver.documents) > 5)
		sema.trim(&resolver.session)
		testing.expect(t, arenas.live_count(&resolver.documents) <= 1)
		testing.expect_value(t, len(resolver.held.held), 0)
	}
}

@(test)
trimming_a_session_to_a_budget_keeps_less :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	resolver, directory := open_project()
	defer testkit.remove_directory(directory)
	defer testkit.close_resolver(resolver)

	memory_kept :: proc(resolver: ^testkit.Resolver, budget: int) -> int {
		file := snapshot.hold_file(main_file(resolver))
		sema.names_in(&resolver.session, file)
		sema.trim(&resolver.session, budget)
		return resolver.cache.idle[0].idle_memory
	}
	everything := memory_kept(resolver, sema.PROGRAM_BUDGET)
	testing.expect(t, memory_kept(resolver, 0) < everything)
	testing.expect(t, sema.memory_held(&resolver.session) == 0)
}

@(test)
the_memory_held_is_that_of_every_file_held :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	resolver, directory := open_project()
	defer testkit.remove_directory(directory)
	defer testkit.close_resolver(resolver)

	expect_all_counted :: proc(t: ^testing.T, resolver: ^testkit.Resolver, loc := #caller_location) {
		expected := 0
		for file in resolver.held.held {
			expected += syntax.memory_of(file)
		}
		testing.expect_value(t, snapshot.memory_held(&resolver.held), expected, loc = loc)
	}
	expect_all_counted(t, resolver)
	file := snapshot.hold_file(main_file(resolver))
	expect_all_counted(t, resolver)
	unparsed := snapshot.memory_held(&resolver.held)
	_ = syntax.tree(file)
	expect_all_counted(t, resolver)
	testing.expect(t, snapshot.memory_held(&resolver.held) > unparsed)
	sema.names_in(&resolver.session, file)
	expect_all_counted(t, resolver)
	testing.expect(t, len(resolver.held.held) > 5)
	sema.trim(&resolver.session)
	expect_all_counted(t, resolver)
	testing.expect_value(t, snapshot.memory_held(&resolver.held), 0)
}

@(test)
a_target_outlives_the_symbols_of_a_session :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	resolver, directory := open_project()
	defer testkit.remove_directory(directory)
	defer testkit.close_resolver(resolver)
	files.limit(&resolver.store, 0)
	resolver.cache.budget = 0

	for name in ([]string{"render", "text", "WIDTH", "trim", "Direction", "South", "Entity", "T", "health", "heal", "target", "amount", "before"}) {
		file := snapshot.hold_file(main_file(resolver))
		symbol := sema.symbol_at(&resolver.session, file, strings.last_index(file.text, name))
		target, is_declared := sema.target_of(&resolver.session, symbol)
		testing.expectf(t, is_declared, "%s has no target", name)

		sema.trim(&resolver.session)
		file = snapshot.hold_file(main_file(resolver))
		found := sema.find_target(&resolver.session, target)
		if !testing.expectf(t, found != nil, "%s is not found at its target", name) {
			continue
		}
		testing.expectf(t, sema.is_target(&resolver.session, found, target), "%s is not declared at its target", name)
		again := sema.symbol_at(&resolver.session, file, strings.last_index(file.text, name))
		testing.expectf(t, sema.is_target(&resolver.session, again, target), "%s has another target after trimming", name)
		other := sema.symbol_at(&resolver.session, file, strings.index(file.text, "before"))
		testing.expectf(t, name == "before" || !sema.is_target(&resolver.session, other, target), "%s and before share a target", name)
	}
}

@(test)
an_unknown_symbol_has_no_target :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	resolver, directory := open_project()
	defer testkit.remove_directory(directory)
	defer testkit.close_resolver(resolver)
	_, is_declared := sema.target_of(&resolver.session, nil)
	testing.expect(t, !is_declared)
	testing.expect(t, sema.find_target(&resolver.session, {}) == nil)
}
