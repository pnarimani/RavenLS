package unit_tests

import "../../src/arenas"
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
	testing.expect_value(t, second, first)
	again := make([]int, 1000, virtual.arena_allocator(second))
	testing.expect_value(t, raw_data(again), raw_data(numbers))
	testing.expect_value(t, again[999], 0)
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
	testing.expect_value(t, len(pool.free), 2)
}
