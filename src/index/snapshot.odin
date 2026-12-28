package index

import "../arenas"
import "../trace"
import "core:mem/virtual"
import "core:slice"
import "core:sync"

ARENA_LIMITS :: arenas.Limits {
	kind       = .Growing,
	reserve    = 1 << 20,
	keep_bytes = 1 << 20,
	max_free   = 1,
}

Snapshot :: struct {
	arena:           ^virtual.Arena,
	pool:            ^arenas.Pool,
	parts:           []Part,
	is_complete:     bool,
	reference_count: int,
	tables:          Tables,
}

@(private)
Part :: struct {
	segment:      ^Segment,
	hidden:       []u64,
	hidden_count: int,
}

create :: proc(pool: ^arenas.Pool, segments: []^Segment, is_complete := true) -> ^Snapshot {
	parts := make([]Part, len(segments), context.temp_allocator)
	for segment, i in segments {
		parts[i].segment = segment
	}
	return create_from_parts(pool, parts, is_complete)
}

declarations_in_package :: proc(snapshot: ^Snapshot, directory: string, allocator := context.allocator) -> []Declaration {
	found := make([dynamic]Declaration, allocator)
	for place in tables_of(snapshot).files[directory] {
		segment := snapshot.parts[place.part].segment
		file := segment.files[place.file]
		for entry in segment.entries[file.first_entry:][:file.entry_count] {
			append(&found, declaration_of(segment, entry))
		}
	}
	return found[:]
}

source_length :: proc(snapshot: ^Snapshot, directory: string) -> (length: int) {
	for place in tables_of(snapshot).files[directory] {
		length += int(snapshot.parts[place.part].segment.files[place.file].length)
	}
	return
}

@(private)
create_from_parts :: proc(pool: ^arenas.Pool, parts: []Part, is_complete: bool) -> ^Snapshot {
	trace.zone("index: create snapshot")
	trace.note("index: parts", len(parts))
	arena := arenas.acquire(pool)
	context.allocator = virtual.arena_allocator(arena)
	snapshot := new(Snapshot)
	snapshot.parts = slice.clone(parts)
	for &part in snapshot.parts {
		retain_segment(part.segment)
		part.hidden = slice.clone(part.hidden)
	}
	snapshot.is_complete = is_complete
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
		for part in snapshot.parts {
			release_segment(part.segment)
		}
		arenas.release(snapshot.pool, snapshot.arena)
	}
}
