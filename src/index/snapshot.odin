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

Listed_Package :: struct {
	collection: string,
	name:       string,
	directory:  string,
}

Snapshot :: struct {
	packages:        []Listed_Package,
	arena:           ^virtual.Arena,
	pool:            ^arenas.Pool,
	parts:           []Part,
	reference_count: int,
}

@(private)
Part :: struct {
	segment:      ^Segment,
	hidden:       []u64,
	hidden_count: int,
}

create_from_segments :: proc(pool: ^arenas.Pool, segments: []^Segment) -> ^Snapshot {
	parts := make([]Part, len(segments), context.temp_allocator)
	for segment, i in segments {
		parts[i].segment = segment
	}
	return create_from_parts(pool, parts)
}

declarations_in_package :: proc(snapshot: ^Snapshot, directory: string, allocator := context.allocator) -> []Declaration {
	found := make([dynamic]Declaration, allocator)
	for part in snapshot.parts {
		segment := part.segment
		for file, i in segment.files {
			if is_hidden(part, File_Id(i)) || text_of(segment, segment.packages[file.pkg].directory) != directory {
				continue
			}
			for entry in segment.entries[file.first_entry:][:file.entry_count] {
				append(&found, declaration_of(segment, entry))
			}
		}
	}
	return found[:]
}

create :: proc(pool: ^arenas.Pool, packages: []Listed_Package) -> ^Snapshot {
	arena := arenas.acquire(pool)
	context.allocator = virtual.arena_allocator(arena)
	snapshot := new(Snapshot)
	snapshot.packages = make([]Listed_Package, len(packages))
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
		for part in snapshot.parts {
			release_segment(part.segment)
		}
		arenas.release(snapshot.pool, snapshot.arena)
	}
}
