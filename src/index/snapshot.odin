package index

import "../arenas"
import "../files"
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
	revision:        files.Revision,
	reference_count: int,
	tables:          Tables,
}

@(private)
Part :: struct {
	segment:      ^Segment,
	hidden:       []u64,
	hidden_count: int,
}

create :: proc(pool: ^arenas.Pool, segments: []^Segment, revision := max(files.Revision)) -> ^Snapshot {
	parts := make([]Part, len(segments), context.temp_allocator)
	for segment, i in segments {
		parts[i].segment = segment
	}
	return create_from_parts(pool, parts, revision)
}

covers :: proc(snapshot: ^Snapshot, root: ^files.Root) -> bool {
	if snapshot == nil {
		return false
	}
	revision := sync.atomic_load(&snapshot.revision)
	return revision > 0 && revision >= root.disk_revision
}

cover :: proc(snapshot: ^Snapshot, revision: files.Revision) {
	sync.atomic_store(&snapshot.revision, max(sync.atomic_load(&snapshot.revision), revision))
}

covered_revision :: proc(snapshot: ^Snapshot) -> files.Revision {
	return sync.atomic_load(&snapshot.revision)
}

uncover :: proc(snapshot: ^Snapshot) {
	sync.atomic_store(&snapshot.revision, 0)
}

declarations_in_package :: proc(snapshot: ^Snapshot, directory: string, allocator := context.allocator) -> []Declaration {
	found := make([dynamic]Declaration, allocator)
	for place in tables_of(snapshot).directories[directory].places {
		segment := place.segment
		file := segment.files[place.file]
		for entry in segment.entries[file.first_entry:][:file.entry_count] {
			append(&found, declaration_of(segment, entry))
		}
	}
	return found[:]
}

source_length :: proc(snapshot: ^Snapshot, directory: string) -> (length: int) {
	for place in tables_of(snapshot).directories[directory].places {
		length += int(place.segment.files[place.file].length)
	}
	return
}

@(private)
create_from_parts :: proc(pool: ^arenas.Pool, parts: []Part, revision: files.Revision) -> ^Snapshot {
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
	snapshot.revision = revision
	snapshot.arena = arena
	snapshot.pool = pool
	snapshot.reference_count = 1
	return snapshot
}

memory_of :: proc(snapshot: ^Snapshot) -> (total: int) {
	total = int(snapshot.arena.total_used)
	for part in snapshot.parts {
		total += int(part.segment.arena.total_used)
	}
	return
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
