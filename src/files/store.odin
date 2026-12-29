package files

import "../arenas"
import "../machine"
import "../syntax"
import "../trace"
import "../workspace"
import "base:runtime"
import "core:hash/xxhash"
import "core:os"
import "core:strings"
import "core:sync"

DEFAULT_BUDGET :: 256 << 20

@(private = "file")
GROWTH_BETWEEN_SEARCHES :: 16

MOST_FILE_ARENAS :: 24_000

@(private = "file")
CROWDING_PER_ARENA :: 64 << 10

Pending :: struct {
	path:      string,
	by_client: bool,
}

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
	account:    ^machine.Account,
	most_arenas: int,
	loaded:     int,
	full_until: int,
	oldest:     ^Content,
	newest:     ^Content,
	pending:    [dynamic]Pending,
	arrived:    proc(data: rawptr),
	data:       rawptr,
	aliases:    [dynamic]workspace.Root_Alias,
}

init_store :: proc(store: ^Store, pool: ^arenas.Pool, budget := DEFAULT_BUDGET, allocator := context.allocator) {
	store.pool = pool
	store.budget = budget
	store.most_arenas = MOST_FILE_ARENAS
	store.allocator = allocator
	store.pending = make([dynamic]Pending, allocator)
	store.aliases = make([dynamic]workspace.Root_Alias, allocator)
}

charge_to :: proc(store: ^Store, account: ^machine.Account) {
	store.account = account
	account.evictors[.File] = {store, evict_excess}
}

destroy_store :: proc(store: ^Store) {
	for waiting in store.pending {
		delete(waiting.path, store.allocator)
	}
	delete(store.pending)
	forget_aliases(store)
	delete(store.aliases)
}

report :: proc(store: ^Store, path: string, by_client := false) {
	{
		sync.guard(&store.mutex)
		append(&store.pending, Pending{strings.clone(path, store.allocator), by_client})
	}
	if store.arrived != nil {
		store.arrived(store.data)
	}
}

has_pending :: proc(store: ^Store) -> bool {
	sync.guard(&store.mutex)
	return len(store.pending) > 0
}

take_pending :: proc(store: ^Store, allocator := context.allocator) -> []Pending {
	sync.guard(&store.mutex)
	taken := make([]Pending, len(store.pending), allocator)
	for waiting, i in store.pending {
		taken[i] = {strings.clone(waiting.path, allocator), waiting.by_client}
		delete(waiting.path, store.allocator)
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
	if file := loaded_file(store, found.content); file != nil {
		return file, .Ok
	}
	trace.zone("files: read", path)
	file := workspace.read_from_disk(store.pool, path, uri_in_editor(store, path, context.temp_allocator))
	if file == nil {
		if !workspace.exists(path) {
			report(store, path)
			return nil, .Changed
		}
		return nil, .Missing
	}
	hash := hash_bytes(transmute([]byte)file.text)
	stamp, exists := workspace.stamp_of(path)
	if !exists || !found.is_racy && stamp != found.stamp || !adopt_hash(store, found.content, hash) {
		syntax.release(file)
		report(store, path)
		return nil, .Changed
	}
	syntax.skip_bodies(file)
	file.content = found.content.id
	return keep_loaded(store, found.content, file), .Ok
}

@(private = "file")
loaded_file :: proc(store: ^Store, found: ^Content) -> ^syntax.File {
	sync.guard(&store.mutex)
	if found.loaded == nil {
		return nil
	}
	use(store, found)
	return syntax.retain(found.loaded)
}

@(private = "file")
adopt_hash :: proc(store: ^Store, found: ^Content, hash: u64) -> bool {
	sync.guard(&store.mutex)
	if found.has_hash {
		return found.hash == hash
	}
	found.hash, found.has_hash = hash, true
	return true
}

read_saved :: proc(root: ^Root, path: string) -> (^syntax.File, bool) {
	file := workspace.read_from_disk(root.store.pool, path, uri_in_editor(root.store, path, context.temp_allocator))
	return file, file != nil
}

hashes_to :: proc(path: string, hash: u64) -> bool {
	trace.count(.Reads)
	content, error := os.read_entire_file(path, context.temp_allocator)
	return error == nil && hash_bytes(content) == hash
}

@(private)
hash_bytes :: proc(data: []byte) -> u64 {
	return u64(xxhash.XXH3_64(data)) if len(data) > 0 else 0
}

@(private)
hash_of :: proc(found: ^Content) -> (hash: u64, has_hash: bool) {
	sync.guard(&found.store.mutex)
	return found.hash, found.has_hash
}

measure :: proc(root: ^Root, path: string) {
	held := entry(root, path)
	if held == nil {
		return
	}
	found := held.content
	store := root.store
	surplus: Surplus
	defer {
		release_surplus(&surplus)
		machine.balance(store.account)
	}
	sync.guard(&store.mutex)
	if found.loaded != nil {
		memory := syntax.memory_of(found.loaded)
		add_loaded(store, memory - found.memory)
		found.memory = memory
		if !syntax.is_shared(found.loaded) {
			store.full_until = 0
		}
		evict(store, nil, &surplus, bound_of(store))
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
			evict(store, nil, &surplus, bound_of(store))
		}
		release_surplus(&surplus)
		if surplus.count < len(surplus.files) {
			return
		}
	}
}

@(private)
forget_loaded :: proc(store: ^Store, found: ^Content) {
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
keep_loaded :: proc(store: ^Store, found: ^Content, file: ^syntax.File) -> ^syntax.File {
	kept := adopt_loaded(store, found, file)
	note_crowding(store)
	machine.balance(store.account)
	return kept
}

@(private = "file")
adopt_loaded :: proc(store: ^Store, found: ^Content, file: ^syntax.File) -> ^syntax.File {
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
	add_loaded(store, found.memory)
	link_newest(store, found)
	evict(store, found, &surplus, max(int) if store.account != nil else store.budget)
	return syntax.retain(file)
}

@(private = "file")
use :: proc(store: ^Store, found: ^Content) {
	if store.newest != found {
		unlink(store, found)
		link_newest(store, found)
	}
}

@(private = "file")
unload :: proc(store: ^Store, found: ^Content) -> ^syntax.File {
	file := found.loaded
	if file == nil {
		return nil
	}
	unlink(store, found)
	add_loaded(store, -found.memory)
	found.loaded = nil
	found.memory = 0
	return file
}

@(private = "file")
add_loaded :: proc(store: ^Store, bytes: int) {
	store.loaded += bytes
	machine.charge(store.account, .File, bytes)
}

@(private = "file")
bound_of :: proc(store: ^Store) -> int {
	if store.account == nil {
		return store.budget
	}
	return store.loaded - max(machine.excess_of(store.account), 0)
}

@(private = "file")
evict_excess :: proc(data: rawptr, excess: int) -> (freed: int) {
	store := (^Store)(data)
	bound: int
	{
		sync.guard(&store.mutex)
		store.full_until = 0
		bound = max(store.loaded - excess, 0)
	}
	for {
		surplus: Surplus
		before, after: int
		{
			sync.guard(&store.mutex)
			before = store.loaded
			evict(store, nil, &surplus, bound)
			after = store.loaded
		}
		release_surplus(&surplus)
		note_crowding(store)
		freed += before - after
		if surplus.count < len(surplus.files) || freed >= excess && !is_crowded(store) {
			return
		}
	}
}

@(private = "file")
is_crowded :: proc(store: ^Store) -> bool {
	return arenas.live_count(store.pool) > store.most_arenas
}

@(private = "file")
note_crowding :: proc(store: ^Store) {
	surplus := max(arenas.live_count(store.pool) - store.most_arenas, 0)
	machine.set_crowding(store.account, surplus * CROWDING_PER_ARENA)
}

@(private = "file")
evict :: proc(store: ^Store, newest: ^Content, surplus: ^Surplus, bound: int) {
	visited := 0
	for surplus.count < len(surplus.files) {
		is_over_budget := store.loaded > max(bound, store.full_until)
		if !is_over_budget && arenas.live_count(store.pool) - surplus.count <= store.most_arenas {
			return
		}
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
link_newest :: proc(store: ^Store, found: ^Content) {
	found.older, found.newer = store.newest, nil
	if store.newest != nil {
		store.newest.newer = found
	} else {
		store.oldest = found
	}
	store.newest = found
}

@(private = "file")
unlink :: proc(store: ^Store, found: ^Content) {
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
