package workspace

import "../arenas"
import "../syntax"
import "../trace"
import "core:sync"

DEFAULT_BULK_BUDGET :: 96 << 20
TREE_BYTES_PER_CODE_BYTE :: 48
OUTLINE_BYTES_PER_CODE_BYTE :: 36

BULK_ARENA_LIMITS :: arenas.Limits {
	reserve    = 1 << 30,
	keep_bytes = 2 << 20,
	max_free   = 16,
}

Bulk_Reader :: struct {
	pool:   arenas.Pool,
	budget: int,
	mutex:  sync.Mutex,
	room:   sync.Cond,
	in_use: int,
}

init_bulk_reader :: proc(reader: ^Bulk_Reader, budget := DEFAULT_BULK_BUDGET, allocator := context.allocator) {
	reader.budget = budget
	arenas.init(&reader.pool, BULK_ARENA_LIMITS, allocator)
}

destroy_bulk_reader :: proc(reader: ^Bulk_Reader) {
	arenas.destroy(&reader.pool)
}

visit_in_bulk :: proc(reader: ^Bulk_Reader, path: string, data: ^$T, visit: proc(file: ^syntax.File, data: ^T), bytes_per_code_byte := TREE_BYTES_PER_CODE_BYTE) -> bool {
	stamp, exists := stamp_of(path)
	if !exists {
		return false
	}
	expected := int(stamp.size) * bytes_per_code_byte
	trace.zone("workspace: visit in bulk", path)
	take_room(reader, expected)
	defer give_room(reader, expected)
	file := read_from_disk(&reader.pool, path, "")
	if file == nil {
		return false
	}
	defer syntax.release(file)
	visit(file, data)
	return true
}

@(private)
take_room :: proc(reader: ^Bulk_Reader, amount: int) {
	sync.guard(&reader.mutex)
	for reader.in_use > 0 && reader.in_use + amount > reader.budget {
		trace.zone("workspace: wait for room")
		sync.wait(&reader.room, &reader.mutex)
	}
	reader.in_use += amount
}

@(private)
give_room :: proc(reader: ^Bulk_Reader, amount: int) {
	{
		sync.guard(&reader.mutex)
		reader.in_use -= amount
	}
	sync.broadcast(&reader.room)
}
