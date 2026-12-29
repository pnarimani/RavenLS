package syntax

import "../arenas"
import "../text"
import "../trace"
import "parser"
import "core:fmt"
import "core:mem"
import "core:mem/virtual"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:slice"
import "core:strings"
import "core:sync"

DOCUMENT_SHARE :: 24

@(private = "file")
DISK_SHARE :: 4

@(private = "file")
LEAST_FOR_A_DOCUMENT :: 256 << 10

ARENA_LIMITS :: arenas.Limits {
	kind       = .Growing,
	reserve    = 64 << 10,
	keep_bytes = 64 << 20,
	max_free   = 4,
}

@(private = "file")
PAGE_SIZE :: 16 << 10

MAX_PARSED_LENGTH :: 16 << 20

Error :: struct {
	offset:  int,
	message: string,
}

File_Id :: distinct u64
Content_Id :: distinct u64

@(private = "file")
last_id: File_Id

File :: struct {
	id:              File_Id,
	content:         Content_Id,
	path:            string,
	uri:             string,
	version:         int,
	text:            string,
	lines:           []i32,
	arena:           ^virtual.Arena,
	pool:            ^arenas.Pool,
	reference_count: int,
	skips_bodies:    bool,
	parsed:          sync.Once,
	parsed_tree:     ast.File,
	parse_errors:    [dynamic]Error,
}

create :: proc(pool: ^arenas.Pool, path: string, version: int, code: string, uri := "") -> ^File {
	trace.zone("syntax: create file", path)
	file := allocate_file(pool, path, version, uri, DISK_SHARE * len(code))
	allocator := virtual.arena_allocator(file.arena)
	file.text = strings.clone(code, allocator)
	file.lines = text.line_starts(file.text, allocator)
	return file
}

create_from_buffer :: proc(pool: ^arenas.Pool, path: string, version: int, buffer: text.Buffer, uri := "", expected := 0) -> ^File {
	trace.zone("syntax: create file from buffer", path)
	content := text.content(buffer)
	file := allocate_file(pool, path, version, uri, max(LEAST_FOR_A_DOCUMENT, DOCUMENT_SHARE * len(content), expected))
	allocator := virtual.arena_allocator(file.arena)
	file.text = strings.clone(content, allocator)
	file.lines = slice.clone(buffer.lines[:], allocator)
	return file
}

retain :: proc(file: ^File) -> ^File {
	sync.atomic_add(&file.reference_count, 1)
	return file
}

release :: proc(file: ^File) {
	if sync.atomic_sub(&file.reference_count, 1) == 1 {
		arenas.release(file.pool, file.arena)
	}
}

begin_file :: proc(pool: ^arenas.Pool, path: string, size: int, uri := "") -> (file: ^File, code: []byte) {
	file = allocate_file(pool, path, 0, uri, DISK_SHARE * size)
	code = make([]byte, size, virtual.arena_allocator(file.arena))
	file.text = string(code)
	return
}

finish_file :: proc(file: ^File, length: int) {
	file.text = file.text[:length]
	file.lines = text.line_starts(file.text, virtual.arena_allocator(file.arena))
}

memory_of :: proc(file: ^File) -> int {
	return mem.align_forward_int(int(virtual.arena_total_used(file.arena)), PAGE_SIZE)
}

parsed_size :: proc(file: ^File) -> int {
	return int(virtual.arena_total_used(file.arena)) if is_parsed(file) else 0
}

is_shared :: proc(file: ^File) -> bool {
	return sync.atomic_load(&file.reference_count) > 1
}

is_parsed :: proc(file: ^File) -> bool {
	return sync.atomic_load_explicit(&file.parsed.done, .Acquire)
}

tree :: proc(file: ^File) -> ^ast.File {
	when trace.IS_ON {
		if !is_parsed(file) {
			trace.zone("syntax: parse or wait for it", file.path)
			sync.once_do(&file.parsed, parse, file)
		}
	}
	sync.once_do(&file.parsed, parse, file)
	return &file.parsed_tree
}

outline :: proc(file: ^File) -> ^ast.File {
	assert(!is_shared(file), "an outline replaces the tree, so nobody else may hold the file")
	sync.once_do(&file.parsed, parse_outline, file)
	return &file.parsed_tree
}

errors :: proc(file: ^File) -> []Error {
	when trace.IS_ON {
		if !is_parsed(file) {
			trace.zone("syntax: parse or wait for it", file.path)
			sync.once_do(&file.parsed, parse, file)
		}
	}
	sync.once_do(&file.parsed, parse, file)
	return file.parse_errors[:]
}

@(private = "file")
allocate_file :: proc(pool: ^arenas.Pool, path: string, version: int, uri: string, at_least: int) -> ^File {
	arena := arenas.acquire(pool, uint(at_least))
	allocator := virtual.arena_allocator(arena)
	file := new(File, allocator)
	file.path = strings.clone(path, allocator)
	file.uri = strings.clone(uri, allocator)
	file.id = sync.atomic_add(&last_id, 1) + 1
	file.version = version
	file.arena = arena
	file.pool = pool
	file.reference_count = 1
	return file
}

@(private = "file")
parse :: proc(data: rawptr) {
	file := (^File)(data)
	state := parser.default_parser()
	state.skips_bodies = file.skips_bodies
	parse_with(file, state)
	if file.skips_bodies {
		virtual.arena_trim(file.arena, 0)
	}
}

@(private = "file")
parse_outline :: proc(data: rawptr) {
	state := parser.default_parser()
	state.is_outline = true
	parse_with((^File)(data), state)
}

@(private = "file")
parse_with :: proc(file: ^File, state: parser.Parser) {
	trace.zone("syntax: parse", file.path)
	trace.note("syntax: bytes", len(file.text))
	state := state
	context.allocator = virtual.arena_allocator(file.arena)
	context.user_ptr = file
	file.parse_errors = make([dynamic]Error)
	file.parsed_tree.fullpath = file.path
	file.parsed_tree.src = file.text
	if len(file.text) > MAX_PARSED_LENGTH {
		return
	}
	state.err = record_error
	state.warn = nil
	parser.parse_file(&state, &file.parsed_tree)
	trace.note("syntax: declarations", len(file.parsed_tree.decls))
}

@(private = "file")
record_error :: proc(position: tokenizer.Pos, message: string, arguments: ..any) {
	file := (^File)(context.user_ptr)
	append(&file.parse_errors, Error{position.offset, fmt.aprintf(message, ..arguments)})
}
