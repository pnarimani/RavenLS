package index

import "../arenas"
import "core:mem/virtual"
import "core:strings"
import "core:sync"

ARENA_LIMITS :: arenas.Limits {
	kind       = .Growing,
	reserve    = 1 << 20,
	keep_bytes = 1 << 20,
	max_free   = 1,
}

Package :: struct {
	collection: string,
	name:       string,
	directory:  string,
}

Snapshot :: struct {
	packages:        []Package,
	arena:           ^virtual.Arena,
	pool:            ^arenas.Pool,
	reference_count: int,
}

create :: proc(pool: ^arenas.Pool, packages: []Package) -> ^Snapshot {
	arena := arenas.acquire(pool)
	context.allocator = virtual.arena_allocator(arena)
	snapshot := new(Snapshot)
	snapshot.packages = make([]Package, len(packages))
	for source, i in packages {
		snapshot.packages[i] = {strings.clone(source.collection), strings.clone(source.name), strings.clone(source.directory)}
	}
	snapshot.arena = arena
	snapshot.pool = pool
	snapshot.reference_count = 1
	return snapshot
}

retain :: proc(snapshot: ^Snapshot) -> ^Snapshot {
	sync.atomic_add(&snapshot.reference_count, 1)
	return snapshot
}

release :: proc(snapshot: ^Snapshot) {
	if sync.atomic_sub(&snapshot.reference_count, 1) == 1 {
		arenas.release(snapshot.pool, snapshot.arena)
	}
}
