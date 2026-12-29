package arenas

import "../trace"
import "base:runtime"
import "base:sanitizer"
import "core:math"
import "core:mem/virtual"
import "core:sync"

IS_QUARANTINING :: .Address in ODIN_SANITIZER_FLAGS
QUARANTINE_SIZE :: 64
NEVER_RELEASED :: "an arena was never released"

Kind :: enum {
	Contiguous,
	Growing,
}

Limits :: struct {
	kind:       Kind,
	reserve:    uint,
	keep_bytes: uint,
	max_free:   int,
}

Pool :: struct {
	limits:    Limits,
	allocator: runtime.Allocator,
	mutex:     sync.Mutex,
	free:      [dynamic]^virtual.Arena,
	released:  [dynamic]^virtual.Arena,
	live:      int,
}

init :: proc(pool: ^Pool, limits: Limits, allocator := context.allocator) {
	pool.limits = limits
	pool.allocator = allocator
	pool.free = make([dynamic]^virtual.Arena, 0, limits.max_free + 1, allocator)
	pool.released = make([dynamic]^virtual.Arena, 0, (QUARANTINE_SIZE + 1) when IS_QUARANTINING else 0, allocator)
}

destroy :: proc(pool: ^Pool) {
	when ODIN_DEBUG {
		assert(live_count(pool) == 0, NEVER_RELEASED)
	}
	give_back_free(pool)
	delete(pool.free)
	for arena in pool.released {
		sanitizer.address_unpoison(arena.curr_block.base, arena.curr_block.committed)
		destroy_arena(pool, arena)
	}
	delete(pool.released)
}

keep_at_most :: proc(pool: ^Pool, bytes: uint) {
	sync.atomic_store(&pool.limits.keep_bytes, bytes)
}

give_back_free :: proc(pool: ^Pool) {
	sync.guard(&pool.mutex)
	for arena in pool.free {
		destroy_arena(pool, arena)
	}
	clear(&pool.free)
}

acquire :: proc(pool: ^Pool, at_least: uint = 0) -> ^virtual.Arena {
	sync.atomic_add(&pool.live, 1)
	first := pool.limits.reserve
	if pool.limits.kind == .Growing && at_least > first {
		first = uint(math.next_power_of_two(int(at_least)))
	}
	if arena := take_free(pool, first, at_least); arena != nil {
		return arena
	}
	trace.zone("arenas: reserve")
	arena := new(virtual.Arena, pool.allocator)
	error: virtual.Allocator_Error
	switch pool.limits.kind {
	case .Contiguous:
		error = virtual.arena_init_static(arena, pool.limits.reserve, 64 << 10)
		arena.default_commit_size = 1 << 20
	case .Growing:
		error = virtual.arena_init_growing(arena, first)
	}
	assert(error == nil, "could not reserve memory for an arena")
	return arena
}

@(private = "file")
take_free :: proc(pool: ^Pool, first, at_least: uint) -> ^virtual.Arena {
	sync.guard(&pool.mutex)
	#reverse for arena, i in pool.free {
		if fits(pool, arena, first, at_least) {
			ordered_remove(&pool.free, i)
			return arena
		}
	}
	return nil
}

@(private = "file")
fits :: proc(pool: ^Pool, arena: ^virtual.Arena, first, at_least: uint) -> bool {
	if pool.limits.kind != .Growing {
		return true
	}
	reserved := arena.curr_block.reserved
	return reserved >= first && (at_least == 0 || reserved <= 4 * first)
}

release :: proc(pool: ^Pool, arena: ^virtual.Arena) {
	defer sync.atomic_sub(&pool.live, 1)
	when IS_QUARANTINING {
		quarantine(pool, arena)
	} else {
		if !recycle(pool, arena) {
			destroy_arena(pool, arena)
		}
	}
}

live_count :: proc(pool: ^Pool) -> int {
	return sync.atomic_load(&pool.live)
}

@(private)
recycle :: proc(pool: ^Pool, arena: ^virtual.Arena) -> bool {
	trace.zone("arenas: recycle")
	trace.note("arenas: used bytes", int(arena.total_used))
	keep_bytes := sync.atomic_load(&pool.limits.keep_bytes)
	first := arena.curr_block
	for first != nil && first.prev != nil {
		first = first.prev
	}
	if first == nil || first.used > keep_bytes {
		return false
	}
	virtual.arena_free_all(arena)
	virtual.arena_trim(arena, keep_bytes)
	if surplus := keep_free(pool, arena); surplus != nil {
		destroy_arena(pool, surplus)
	}
	return true
}

@(private = "file")
keep_free :: proc(pool: ^Pool, arena: ^virtual.Arena) -> (surplus: ^virtual.Arena) {
	sync.guard(&pool.mutex)
	append(&pool.free, arena)
	if len(pool.free) <= pool.limits.max_free {
		return nil
	}
	smallest := 0
	for held, i in pool.free {
		if held.curr_block.reserved < pool.free[smallest].curr_block.reserved {
			smallest = i
		}
	}
	surplus = pool.free[smallest]
	ordered_remove(&pool.free, smallest)
	return
}

@(private)
quarantine :: proc(pool: ^Pool, arena: ^virtual.Arena) {
	for arena.curr_block != nil && arena.curr_block.prev != nil {
		virtual.arena_growing_free_last_memory_block(arena)
	}
	if arena.curr_block == nil {
		destroy_arena(pool, arena)
		return
	}
	sanitizer.address_poison(arena.curr_block.base, arena.curr_block.committed)
	oldest: ^virtual.Arena
	{
		sync.guard(&pool.mutex)
		append(&pool.released, arena)
		if len(pool.released) > QUARANTINE_SIZE {
			oldest = pool.released[0]
			ordered_remove(&pool.released, 0)
		}
	}
	if oldest != nil {
		sanitizer.address_unpoison(oldest.curr_block.base, oldest.curr_block.committed)
		destroy_arena(pool, oldest)
	}
}

@(private)
destroy_arena :: proc(pool: ^Pool, arena: ^virtual.Arena) {
	trace.zone("arenas: destroy")
	virtual.arena_destroy(arena)
	free(arena, pool.allocator)
}
