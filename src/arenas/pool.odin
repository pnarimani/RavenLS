package arenas

import "base:runtime"
import "core:mem/virtual"
import "core:sync"

Limits :: struct {
	reserve:    uint,
	keep_bytes: uint,
	max_free:   int,
}

Pool :: struct {
	limits:    Limits,
	allocator: runtime.Allocator,
	mutex:     sync.Mutex,
	free:      [dynamic]^virtual.Arena,
	live:      int,
}

init :: proc(pool: ^Pool, limits: Limits, allocator := context.allocator) {
	pool.limits = limits
	pool.allocator = allocator
	pool.free = make([dynamic]^virtual.Arena, 0, limits.max_free, allocator)
}

destroy :: proc(pool: ^Pool) {
	for arena in pool.free {
		destroy_arena(pool, arena)
	}
	delete(pool.free)
}

acquire :: proc(pool: ^Pool) -> ^virtual.Arena {
	sync.atomic_add(&pool.live, 1)
	{
		sync.guard(&pool.mutex)
		if len(pool.free) > 0 {
			return pop(&pool.free)
		}
	}
	arena := new(virtual.Arena, pool.allocator)
	error := virtual.arena_init_static(arena, pool.limits.reserve, 64 << 10)
	assert(error == nil, "could not reserve memory for an arena")
	arena.default_commit_size = 1 << 20
	return arena
}

release :: proc(pool: ^Pool, arena: ^virtual.Arena) {
	virtual.arena_static_reset_to(arena, 0)
	virtual.arena_trim(arena, pool.limits.keep_bytes)
	kept: bool
	{
		sync.guard(&pool.mutex)
		if len(pool.free) < pool.limits.max_free {
			append(&pool.free, arena)
			kept = true
		}
	}
	if !kept {
		destroy_arena(pool, arena)
	}
	sync.atomic_sub(&pool.live, 1)
}

live_count :: proc(pool: ^Pool) -> int {
	return sync.atomic_load(&pool.live)
}

@(private)
destroy_arena :: proc(pool: ^Pool, arena: ^virtual.Arena) {
	virtual.arena_destroy(arena)
	free(arena, pool.allocator)
}
