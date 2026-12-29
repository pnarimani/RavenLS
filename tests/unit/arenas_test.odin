package unit_tests

import "../../src/arenas"
import "../../src/syntax"
import "../../src/text"
import "base:sanitizer"
import "core:fmt"
import "core:mem/virtual"
import "core:strings"
import "core:testing"

@(test)
released_arenas_are_reused_and_come_back_zeroed :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, {reserve = 64 << 20, keep_bytes = 1 << 20, max_free = 2})
	defer arenas.destroy(&pool)

	first := arenas.acquire(&pool)
	numbers := make([]int, 1000, virtual.arena_allocator(first))
	numbers[999] = 7
	testing.expect_value(t, arenas.live_count(&pool), 1)
	arenas.release(&pool, first)
	testing.expect_value(t, arenas.live_count(&pool), 0)

	second := arenas.acquire(&pool)
	defer arenas.release(&pool, second)
	again := make([]int, 1000, virtual.arena_allocator(second))
	testing.expect_value(t, again[999], 0)
	testing.expect_value(t, second == first, !arenas.IS_QUARANTINING)
	testing.expect_value(t, raw_data(again) == raw_data(numbers), !arenas.IS_QUARANTINING)
}

@(test)
free_arenas_beyond_the_limit_are_given_back :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, {reserve = 64 << 20, keep_bytes = 1 << 20, max_free = 2})
	defer arenas.destroy(&pool)

	taken: [5]^virtual.Arena
	for &arena in taken {
		arena = arenas.acquire(&pool)
	}
	for arena in taken {
		arenas.release(&pool, arena)
	}
	testing.expect_value(t, len(pool.free), 0 when arenas.IS_QUARANTINING else 2)
	arenas.give_back_free(&pool)
	testing.expect_value(t, len(pool.free), 0)
}

@(test)
released_memory_stays_poisoned_for_the_address_sanitizer :: proc(t: ^testing.T) {
	for kind in arenas.Kind {
		pool: arenas.Pool
		arenas.init(&pool, {kind = kind, reserve = 1 << 20, keep_bytes = 1 << 20, max_free = 2})
		defer arenas.destroy(&pool)

		arena := arenas.acquire(&pool)
		numbers := make([]int, 10, virtual.arena_allocator(arena))
		testing.expect(t, !sanitizer.address_is_poisoned(&numbers[3]))
		arenas.release(&pool, arena)
		for _ in 0 ..< 5 {
			arenas.release(&pool, arenas.acquire(&pool))
		}
		testing.expect_value(t, sanitizer.address_is_poisoned(&numbers[3]), arenas.IS_QUARANTINING)
	}
}

@(test)
growing_arenas_hold_more_than_their_first_block_and_are_reused_when_small :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, {kind = .Growing, reserve = 64 << 10, keep_bytes = 256 << 10, max_free = 2})
	defer arenas.destroy(&pool)

	small := arenas.acquire(&pool)
	bytes := make([]byte, 5 << 20, virtual.arena_allocator(small))
	bytes[len(bytes) - 1] = 1
	arenas.release(&pool, small)
	testing.expect_value(t, len(pool.free), 0 when arenas.IS_QUARANTINING else 1)
}

@(test)
the_tree_of_a_large_file_stays_mapped_for_its_next_version :: proc(t: ^testing.T) {
	source := strings.builder_make(context.temp_allocator)
	strings.write_string(&source, "package large\n")
	for i in 0 ..< 10_000 {
		fmt.sbprintf(&source, "value_%d :: proc(a, b: int) -> int {{ return a * b + %d }}\n", i, i)
	}
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)

	buffer: text.Buffer
	text.set_content(&buffer, strings.to_string(source))
	defer text.destroy_buffer(&buffer)
	used := 0
	for version in 1 ..< 3 {
		file := syntax.create_from_buffer(&pool, "large.odin", version, buffer, expected = used)
		syntax.tree(file)
		used = syntax.parsed_size(file)
		syntax.release(file)
	}

	next := syntax.create_from_buffer(&pool, "large.odin", 3, buffer, expected = used)
	defer syntax.release(next)
	testing.expect(t, used > 8 << 20)
	testing.expect(t, arenas.IS_QUARANTINING || next.arena.curr_block.committed >= uint(used))
}

@(test)
a_file_reserves_address_space_in_step_with_its_text :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, syntax.ARENA_LIMITS)
	defer arenas.destroy(&pool)

	small := syntax.create(&pool, "small.odin", 1, "package small\n")
	defer syntax.release(small)
	syntax.tree(small)

	testing.expect(t, small.arena.total_reserved <= 256 << 10)
}

@(test)
memory_too_large_to_keep_is_given_back :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, {kind = .Growing, reserve = 64 << 10, keep_bytes = 256 << 10, max_free = 2})
	defer arenas.destroy(&pool)

	large := arenas.acquire(&pool, 4 << 20)
	bytes := make([]byte, 3 << 20, virtual.arena_allocator(large))
	bytes[0] = 1
	arenas.release(&pool, large)

	testing.expect_value(t, len(pool.free), 0)
}

@(test)
an_arena_that_reserved_much_and_used_little_is_reused :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, {kind = .Growing, reserve = 64 << 10, keep_bytes = 256 << 10, max_free = 2})
	defer arenas.destroy(&pool)

	large := arenas.acquire(&pool, 4 << 20)
	_ = make([]byte, 64 << 10, virtual.arena_allocator(large))
	arenas.release(&pool, large)

	testing.expect_value(t, len(pool.free), 0 when arenas.IS_QUARANTINING else 1)
}

@(test)
small_arenas_do_not_push_out_a_large_one :: proc(t: ^testing.T) {
	pool: arenas.Pool
	arenas.init(&pool, {kind = .Growing, reserve = 64 << 10, keep_bytes = 8 << 20, max_free = 2})
	defer arenas.destroy(&pool)

	large := arenas.acquire(&pool, 4 << 20)
	small: [3]^virtual.Arena
	for &arena in small {
		arena = arenas.acquire(&pool)
	}
	arenas.release(&pool, large)
	for arena in small {
		arenas.release(&pool, arena)
	}

	again := arenas.acquire(&pool, 4 << 20)
	defer arenas.release(&pool, again)
	testing.expect_value(t, again == large, !arenas.IS_QUARANTINING)
}
