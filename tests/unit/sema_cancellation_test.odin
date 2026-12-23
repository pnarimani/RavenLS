package unit_tests

import "../../src/sema"
import "../../src/snapshot"
import "../testkit"
import "core:strings"
import "core:testing"

@(private = "file")
INTERRUPTED :: `package game

Circle :: struct { radius: f32 }
Square :: struct { side: f32 }
Shape :: union { Circle, Square }
Grid :: struct($W: int, $T: typeid) { cells: [W]T }
IS_SMALL :: size_of(Shape) < 4

foreign import system "system:c"
@(default_calling_convention="stdcall")
foreign system {
	beep :: proc(count: i32) ---
}

scaled :: proc(value: $T, by := 2) -> (result: T, ok: bool) { return value, true }

Distance :: distinct u64

copied :: asm(value: u64) -> (result: u64) [
	scratch: Distance = %rcx,
] {
	mov scratch, value
	mov result, scratch
}

main :: proc(shape: Shape) {
	size := 1.5
	switch found in shape {
	case Circle:
		when IS_SMALL {
			size := "in the case"
		}
		in_case := size
	case Square:
		side := found.side
	}
	for shape_index in 0 ..< 3 {
		when IS_SMALL {
			size := "in the loop"
		}
		in_loop := size
	}
	if first, ok := scaled(shape); ok {
		when IS_SMALL {
			size := "in the branch"
		}
		in_branch := size
	}
	{
		when IS_SMALL {
			size := "in the block"
		}
		in_block := size
	}
	grid: Grid(4, Circle)
	cell := grid.cells[0].radius
	area := proc(circle: Circle) -> f32 {
		return circle.radius
	}
}
`

@(private = "file")
answers_in :: proc(resolver: ^testkit.Resolver) -> string {
	file := snapshot.hold_file(&resolver.files, testkit.path_in(resolver.directory, "main.odin"))
	answers := strings.builder_make(context.temp_allocator)
	for name in sema.names_in(&resolver.session, file) {
		strings.write_string(&answers, file.text[name.start:name.end])
		strings.write_string(&answers, ": ")
		if name.symbol != nil {
			strings.write_string(&answers, sema.text_of_type(&resolver.session, sema.type_of(&resolver.session, name.symbol)))
		}
		strings.write_string(&answers, "\n")
	}
	return strings.to_string(answers)
}

@(private = "file")
expect_same_lines :: proc(t: ^testing.T, found, expected: string, steps: int, loc := #caller_location) -> bool {
	rest := expected
	for line in strings.split_lines(found) {
		wanted, _ := strings.split_lines_iterator(&rest)
		if line != wanted {
			return testing.expectf(t, false, "cut off after %d steps: expected %q, got %q", steps, wanted, line, loc = loc)
		}
	}
	return testing.expect_value(t, len(found), len(expected), loc = loc)
}

@(test)
a_request_cut_off_at_any_step_leaves_no_wrong_answers :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	directory := testkit.create_directory(nil)
	defer testkit.remove_directory(directory)
	testkit.configure_odin_root(directory, ODIN_ROOT)
	testkit.write_file(directory, "main.odin", INTERRUPTED)
	resolver := testkit.open_resolver(directory)
	defer testkit.close_resolver(resolver)
	restart :: proc(resolver: ^testkit.Resolver, step_limit: int) {
		testkit.end_resolving(resolver)
		resolver.cache.step_limit = step_limit
		testkit.begin_resolving(resolver)
	}
	expected := answers_in(resolver)
	is_cut_off := true
	for steps := 1; is_cut_off; steps += 1 {
		testkit.end_resolving(resolver)
		sema.forget_programs(&resolver.cache)
		testkit.begin_resolving(resolver)
		restart(resolver, steps)
		is_cut_off = answers_in(resolver) == ""
		restart(resolver, sema.MAX_STEPS)
		if !expect_same_lines(t, answers_in(resolver), expected, steps) {
			return
		}
	}
}
