package integration_tests

import "../semantics"
import "core:mem/virtual"
import "core:testing"

@(private = "file")
EDITS :: 60

@(test)
random_edits_give_the_same_answers_as_a_fresh_start :: proc(t: ^testing.T) {
	for seed in u64(1) ..= 2 {
		arena: virtual.Arena
		defer virtual.arena_destroy(&arena)
		context.allocator = virtual.arena_allocator(&arena)
		result := semantics.edit_randomly(EDITS, seed)
		testing.expect(t, result.names > 0)
		for disagreement in result.disagreements {
			testing.expect(t, false, disagreement)
		}
	}
}
