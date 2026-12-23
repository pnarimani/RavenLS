package unit_tests

import "../../src/sema"
import "../../src/snapshot"
import "../testkit"
import "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
LIBRARY :: `package library

List :: struct($T: typeid) {
	items: [dynamic]T,
	first: T,
}

Wrapper :: struct($T: typeid) {
	inner: List(T),
}

Entry :: struct($K, $V: typeid) {
	key:   K,
	value: V,
}

entries_of :: proc(m: $M/map[$K]$V) -> []Entry(K, V) {
	return nil
}

Particle :: struct {
	x, y: f32,
}

Particles :: struct {
	all: #soa[]Particle,
}

LOW :: 3

names := [?]string{"a", "b"}

Packed :: bit_field u32 {
	low:    u8 | LOW,
	middle: u8 | len([LOW + 2]int),
	high:   u8 | min(8, len(names[:])),
}

Aligned :: struct #align(size_of([LOW + 1]u32)) {
	x: f32,
}
`

@(private = "file")
expect_same_after_edits :: proc(t: ^testing.T, declarations, expression, expected: string, loc := #caller_location) {
	context.allocator = context.temp_allocator
	write_user :: proc(directory, declarations, expression: string, round: int) {
		extra := strings.repeat(fmt.tprintf("Extra%d :: struct {{ a%d: [%d]int }}\n", round, round, round + 1), round % 7)
		testkit.write_file(directory, "main.odin", fmt.tprintf("package game\n\nimport \"library\"\n\n%s\n%s\nuse :: proc() {{\n\tresult := %s\n}}\n", extra, declarations, expression))
	}
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	testkit.write_file(directory, "library/library.odin", LIBRARY)
	write_user(directory, declarations, expression, 0)
	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)
	for round in 0 ..< 60 {
		write_user(directory, declarations, expression, round)
		testkit.end_resolving(resolver)
		testkit.begin_resolving(resolver)
		file := snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, "main.odin"))
		start := strings.last_index(file.text, expression)
		type := sema.type_between(&resolver.session, file, start, start + len(expression))
		found := sema.text_of_definition(&resolver.session, type)
		if !testing.expectf(t, found == expected, "after %d edits: expected %s, got %s", round, expected, found, loc = loc) {
			return
		}
	}
}

@(test)
nested_generics_of_a_library_survive_edits_of_their_user :: proc(t: ^testing.T) {
	expect_same_after_edits(t, "Player :: struct { health: int }\nwrapped: library.Wrapper(Player)\n", "wrapped.inner.first", "struct {health: int}")
}

@(test)
generic_results_of_a_library_survive_edits_of_their_user :: proc(t: ^testing.T) {
	expect_same_after_edits(t, "Player :: struct { health: int }\nplayers: map[int]Player\n", "library.entries_of(players)[0].value", "struct {health: int}")
}

@(test)
columns_of_a_library_survive_edits_of_their_user :: proc(t: ^testing.T) {
	expect_same_after_edits(t, "particles: library.Particles\n", "particles.all.x", "[^]f32")
}

@(test)
layouts_of_a_library_survive_edits_of_their_user :: proc(t: ^testing.T) {
	expect_same_after_edits(t, "", "library.Packed{}", "bit_field u32 {low: u8 | 3, middle: u8 | 5, high: u8 }")
	expect_same_after_edits(t, "", "[align_of(library.Aligned)]int{}", "[16]int")
}
