package unit_tests

import "../../src/arenas"
import "base:sanitizer"
import "core:mem/virtual"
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
