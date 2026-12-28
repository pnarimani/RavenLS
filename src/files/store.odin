package files

import "../arenas"
import "../syntax"
import "../trace"
import "../workspace"
import "base:runtime"
import "core:hash/xxhash"
import "core:strings"
import "core:sync"

DEFAULT_BUDGET :: 256 << 20

@(private = "file")
GROWTH_BETWEEN_SEARCHES :: 16

Read_Result :: enum {
	Ok,
	Missing,
	Changed,
}

Store :: struct {
	pool:       ^arenas.Pool,
	allocator:  runtime.Allocator,
	mutex:      sync.Mutex,
	budget:     int,
	loaded:     int,
	full_until: int,
	oldest:     ^Entry,
	newest:     ^Entry,
	pending:    [dynamic]string,
	arrived:    proc(data: rawptr),
	data:       rawptr,
	uri_of:     proc(data: rawptr, path: string, allocator: runtime.Allocator) -> string,
}

init_store :: proc(store: ^Store, pool: ^arenas.Pool, budget := DEFAULT_BUDGET, allocator := context.allocator) {
	store.pool = pool
	store.budget = budget
	store.allocator = allocator
	store.pending = make([dynamic]string, allocator)
}

destroy_store :: proc(store: ^Store) {
	for path in store.pending {
		delete(path, store.allocator)
	}
	delete(store.pending)
}

report :: proc(store: ^Store, path: string) {
	{
		sync.guard(&store.mutex)
		append(&store.pending, strings.clone(path, store.allocator))
	}
	if store.arrived != nil {
		store.arrived(store.data)
	}
}

take_pending :: proc(store: ^Store, allocator := context.allocator) -> []string {
	sync.guard(&store.mutex)
	taken := make([]string, len(store.pending), allocator)
	for path, i in store.pending {
		taken[i] = strings.clone(path, allocator)
		delete(path, store.allocator)
	}
	clear(&store.pending)
	return taken
}

read :: proc(root: ^Root, path: string) -> (^syntax.File, Read_Result) {
	store := root.store
	found := entry(root, path)
	if found == nil {
		return nil, .Missing
	}
	if found.open != nil {
		return syntax.retain(found.open), .Ok
	}
	if file := loaded_file(store, found); file != nil {
		return file, .Ok
	}
	trace.zone("files: read", path)
	uri := store.uri_of(store.data, path, context.temp_allocator) if store.uri_of != nil else workspace.uri_from_path(path, context.temp_allocator)
	file := workspace.read_from_disk(store.pool, path, uri)
	if file == nil {
		report(store, path)
		return nil, .Changed
	}
	hash := u64(xxhash.XXH3_64(transmute([]byte)file.text))
	stamp, exists := workspace.stamp_of(path)
	if !exists || !found.is_racy && stamp != found.stamp || !adopt_hash(store, found, hash) {
		syntax.release(file)
		report(store, path)
		return nil, .Changed
	}
	syntax.skip_bodies(file)
	file.content = found.content
	return keep_loaded(store, found, file), .Ok
}

@(private = "file")
loaded_file :: proc(store: ^Store, found: ^Entry) -> ^syntax.File {
	sync.guard(&store.mutex)
	if found.loaded == nil {
		return nil
	}
	if !found.is_fixed {
		use(store, found)
	}
	return syntax.retain(found.loaded)
}

@(private = "file")
adopt_hash :: proc(store: ^Store, found: ^Entry, hash: u64) -> bool {
	sync.guard(&store.mutex)
	if found.has_hash {
		return found.hash == hash
	}
	found.hash, found.has_hash = hash, true
	return true
}

measure :: proc(root: ^Root, path: string) {
	found := entry(root, path)
	if found == nil {
		return
	}
	store := root.store
	surplus: Surplus
	defer release_surplus(&surplus)
	sync.guard(&store.mutex)
	if found.loaded != nil {
		memory := syntax.memory_of(found.loaded)
		store.loaded += memory - found.memory
		found.memory = memory
		evict(store, nil, &surplus)
	}
}

limit :: proc(store: ^Store, budget: int) {
	sync.guard(&store.mutex)
	store.budget = budget
	store.full_until = 0
}

loaded_memory :: proc(store: ^Store) -> int {
	sync.guard(&store.mutex)
	return store.loaded
}

budget_of :: proc(store: ^Store) -> int {
	sync.guard(&store.mutex)
	return store.budget
}

trim :: proc(store: ^Store) {
	trace.zone("files: trim")
	{
		sync.guard(&store.mutex)
		store.full_until = 0
	}
	for {
		surplus: Surplus
		{
			sync.guard(&store.mutex)
			evict(store, nil, &surplus)
		}
		release_surplus(&surplus)
		if surplus.count < len(surplus.files) {
			return
		}
	}
}

@(private)
forget_loaded :: proc(store: ^Store, found: ^Entry) {
	file: ^syntax.File
	{
		sync.guard(&store.mutex)
		file = unload(store, found)
	}
	if file != nil {
		syntax.release(file)
	}
}

@(private = "file")
Surplus :: struct {
	files: [16]^syntax.File,
	count: int,
}

@(private = "file")
release_surplus :: proc(surplus: ^Surplus) {
	for file in surplus.files[:surplus.count] {
		syntax.release(file)
	}
}

@(private = "file")
keep_loaded :: proc(store: ^Store, found: ^Entry, file: ^syntax.File) -> ^syntax.File {
	surplus: Surplus
	defer release_surplus(&surplus)
	sync.guard(&store.mutex)
	if found.loaded != nil {
		syntax.release(file)
		use(store, found)
		return syntax.retain(found.loaded)
	}
	found.loaded = file
	found.memory = syntax.memory_of(file)
	store.loaded += found.memory
	link_newest(store, found)
	evict(store, found, &surplus)
	return syntax.retain(file)
}

@(private = "file")
use :: proc(store: ^Store, found: ^Entry) {
	if store.newest != found {
		unlink(store, found)
		link_newest(store, found)
	}
}

@(private = "file")
unload :: proc(store: ^Store, found: ^Entry) -> ^syntax.File {
	file := found.loaded
	if file == nil {
		return nil
	}
	if found.is_fixed {
		found.loaded = nil
		return file
	}
	unlink(store, found)
	store.loaded -= found.memory
	found.loaded = nil
	found.memory = 0
	return file
}

@(private = "file")
evict :: proc(store: ^Store, newest: ^Entry, surplus: ^Surplus) {
	visited := 0
	for surplus.count < len(surplus.files) && store.loaded > max(store.budget, store.full_until) {
		oldest := store.oldest
		if oldest == nil || visited > 1024 {
			store.full_until = store.loaded + store.budget / GROWTH_BETWEEN_SEARCHES
			return
		}
		if oldest == newest || syntax.is_shared(oldest.loaded) {
			visited += 1
			use(store, oldest)
			if store.oldest == oldest {
				return
			}
			continue
		}
		surplus.files[surplus.count] = unload(store, oldest)
		surplus.count += 1
	}
}

@(private = "file")
link_newest :: proc(store: ^Store, found: ^Entry) {
	found.older, found.newer = store.newest, nil
	if store.newest != nil {
		store.newest.newer = found
	} else {
		store.oldest = found
	}
	store.newest = found
}

@(private = "file")
unlink :: proc(store: ^Store, found: ^Entry) {
	if found.older != nil {
		found.older.newer = found.newer
	} else {
		store.oldest = found.newer
	}
	if found.newer != nil {
		found.newer.older = found.older
	} else {
		store.newest = found.older
	}
	found.older, found.newer = nil, nil
}
