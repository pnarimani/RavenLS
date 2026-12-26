package index

import "../arenas"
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

declarations_in_package :: proc(snapshot: ^Snapshot, directory: string, allocator := context.allocator, with_untaken := false) -> []Declaration {
	found := make([dynamic]Declaration, allocator)
	for part in snapshot.parts {
		segment := part.segment
		for file, i in segment.files {
			if is_hidden(part, File_Id(i)) || text_of(segment, segment.packages[file.pkg].directory) != directory {
				continue
			}
			for entry in segment.entries[file.first_entry:][:file.entry_count] {
				if .Untaken in segment.symbols[entry].flags && !with_untaken {
					continue
				}
				append(&found, declaration_of(segment, entry))
			}
		}
	}
	return found[:]
}

declarations_named :: proc(snapshot: ^Snapshot, directory, name: string, allocator := context.allocator) -> []Declaration {
	found := make([dynamic]Declaration, allocator)
	for part in snapshot.parts {
		segment := part.segment
		name_id := find_name(segment, name) or_continue
		for id in segment.first_symbols[name_id] ..< segment.first_symbols[name_id + 1] {
			symbol := segment.symbols[id]
			if !is_hidden(part, symbol.file) && directory_of(segment, symbol) == directory {
				append(&found, declaration_of(segment, id))
			}
		}
	}
	return found[:]
}

restricted_declarations_named :: proc(snapshot: ^Snapshot, directory, name: string, allocator := context.allocator) -> []Declaration {
	found := make([dynamic]Declaration, allocator)
	key := key_of_name(directory, name)
	for part in snapshot.parts {
		segment := part.segment
		for row in rows_with_key(segment.restricted, segment.restricted_filter, key) {
			symbol := segment.symbols[row.symbol]
			if !is_hidden(part, symbol.file) && text_of(segment, segment.names[symbol.name]) == name && directory_of(segment, symbol) == directory {
				append(&found, declaration_of(segment, row.symbol))
			}
		}
	}
	return found[:]
}

source_length :: proc(snapshot: ^Snapshot, directory: string) -> (length: int) {
	for part in snapshot.parts {
		segment := part.segment
		for file, i in segment.files {
			if !is_hidden(part, File_Id(i)) && text_of(segment, segment.packages[file.pkg].directory) == directory {
				length += int(file.length)
			}
		}
	}
	return
}

@(private)
create_from_parts :: proc(pool: ^arenas.Pool, parts: []Part, is_complete: bool) -> ^Snapshot {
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
