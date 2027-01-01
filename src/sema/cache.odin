package sema

import "../arenas"
import "../machine"
import "../syntax"
import "../trace"
import "../workspace"
import "base:runtime"
import "core:mem/virtual"
import "core:sync"

TABLE_BUDGET :: 64 << 20
MAX_IDLE_PROGRAMS :: 2
PROGRAM_BUDGET :: 512 << 20

@(private = "file")
TABLES_IN_BATCH :: 16

TABLE_ARENA_LIMITS :: arenas.Limits {
	kind       = .Growing,
	reserve    = 32 << 10,
	keep_bytes = 64 << 10,
	max_free   = 32,
}

Cache :: struct {
	allocator:        runtime.Allocator,
	tables:           arenas.Pool,
	programs:         arenas.Pool,
	mutex:            sync.Mutex,
	account:          ^machine.Account,
	known:            map[syntax.File_Id]^Known_Table,
	oldest:           ^Known_Table,
	latest:           ^Known_Table,
	newest:           map[string]syntax.File_Id,
	idle:             [dynamic]^Program,
	table_budget:     int,
	table_memory:     int,
	budget:           int,
	max_idle:         int,
	step_limit:       int,
	shared:           ^Cache,
}

@(private)
Known_Table :: struct {
	table:        ^Declaration_Table,
	id:           syntax.File_Id,
	older, newer: ^Known_Table,
}

@(private)
Declaration_Table :: struct {
	using declarations: Declarations,
	path:               string,
	arena:              ^virtual.Arena,
	pool:               ^arenas.Pool,
	reference_count:    int,
}

init_cache :: proc(cache: ^Cache, table_budget := TABLE_BUDGET, budget := PROGRAM_BUDGET, shared: ^Cache = nil, allocator := context.allocator) {
	arenas.init(&cache.tables, TABLE_ARENA_LIMITS, allocator)
	arenas.init(&cache.programs, PROGRAM_ARENA_LIMITS, allocator)
	cache.allocator = allocator
	cache.table_budget = table_budget
	cache.budget = budget
	cache.max_idle = MAX_IDLE_PROGRAMS
	cache.step_limit = MAX_STEPS
	cache.shared = shared
	cache.known = make(map[syntax.File_Id]^Known_Table, allocator)
	cache.newest = make(map[string]syntax.File_Id, allocator)
	cache.idle = make([dynamic]^Program, allocator)
}

charge_to :: proc(cache: ^Cache, account: ^machine.Account) {
	cache.account = account
	account.evictors[.Table] = {cache, evict_tables}
	account.evictors[.Program] = {cache, evict_programs}
}

room_in :: proc(cache: ^Cache) -> int {
	return sync.atomic_load(&cache.budget)
}

limit_cache :: proc(cache: ^Cache, budget, table_budget, max_idle: int) {
	sync.atomic_store(&cache.budget, budget)
	sync.guard(&cache.mutex)
	cache.table_budget = table_budget
	cache.max_idle = max_idle
}

trim_cache :: proc(cache: ^Cache) {
	trace.zone("sema: trim cache")
	budget := room_in(cache)
	forget_surplus_programs(cache, budget = budget)
	if c := pop_idle(cache, nil); c != nil {
		forget_unused_packages(c, budget)
		keep_idle(cache, c)
		forget_surplus_programs(cache, budget = budget)
	}
	for {
		sync.guard(&cache.mutex)
		for _ in 0 ..< TABLES_IN_BATCH {
			if cache.account != nil || cache.table_memory <= cache.table_budget || len(cache.known) == 0 {
				return
			}
			forget_least_used(cache)
		}
	}
}

idle_memory :: proc(cache: ^Cache) -> (total: int) {
	sync.guard(&cache.mutex)
	for c in cache.idle {
		total += c.idle_memory
	}
	return
}

destroy_cache :: proc(cache: ^Cache) {
	forget_programs(cache)
	delete(cache.idle)
	for _, known in cache.known {
		release_table(known.table)
		free(known, cache.allocator)
	}
	delete(cache.known)
	delete(cache.newest)
	arenas.destroy(&cache.programs)
	arenas.destroy(&cache.tables)
}

forget_programs :: proc(cache: ^Cache) {
	for {
		c := pop_idle(cache, nil)
		if c == nil {
			return
		}
		destroy_program(c)
	}
}

@(private = "file")
pop_idle :: proc(cache: ^Cache, settings: ^workspace.Settings) -> ^Program {
	trace.begin("sema: lock cache")
	sync.guard(&cache.mutex)
	trace.end()
	#reverse for c, i in cache.idle {
		if settings == nil || c.settings == settings {
			return remove_idle(cache, i)
		}
	}
	return nil
}

@(private)
take_program :: proc(cache: ^Cache, session: ^Session) -> ^Program {
	trace.zone("sema: take program")
	settings := session.files.view.settings
	c := pop_idle(cache, settings)
	if c == nil {
		c = create_program(&cache.programs, settings, cache.allocator)
	}
	begin_program(c, session)
	return c
}

@(private)
return_program :: proc(cache: ^Cache, c: ^Program, budget: int) {
	trace.zone("sema: return program")
	trace.note("sema: steps", c.steps)
	when CHECKS_OWNERSHIP {
		check_ownership(c)
	}
	forget_unused_packages(c, budget)
	shared := budget_of(c.session)
	c.session = nil
	keep_idle(cache, c)
	forget_surplus_programs(cache, budget = shared)
	if room_in(cache) < shared {
		trim_cache(cache)
	}
	machine.balance(cache.account)
}

@(private = "file")
keep_idle :: proc(cache: ^Cache, c: ^Program) {
	c.idle_memory = memory_of_packages(c)
	c.charged = resolved_memory_of(c)
	machine.charge(cache.account, .Program, c.charged)
	trace.begin("sema: lock cache")
	sync.guard(&cache.mutex)
	trace.end()
	append(&cache.idle, c)
}

@(private)
remove_idle :: proc(cache: ^Cache, i: int) -> ^Program {
	c := cache.idle[i]
	ordered_remove(&cache.idle, i)
	machine.charge(cache.account, .Program, -c.charged)
	return c
}

@(private = "file")
evict_tables :: proc(data: rawptr, excess: int) -> (freed: int) {
	cache := (^Cache)(data)
	sync.guard(&cache.mutex)
	for known := cache.oldest; known != nil && freed < excess; {
		newer := known.newer
		if sync.atomic_load(&known.table.reference_count) == 1 {
			freed += memory_of_table(known.table)
			forget_table(cache, known.id)
		}
		known = newer
	}
	return
}

@(private = "file")
evict_programs :: proc(data: rawptr, excess: int) -> (freed: int) {
	cache := (^Cache)(data)
	for freed < excess {
		surplus := take_idle_beyond_one(cache)
		if surplus == nil {
			break
		}
		freed += surplus.charged
		destroy_program(surplus)
	}
	if freed >= excess {
		return
	}
	if c := pop_idle(cache, nil); c != nil {
		before := c.charged
		forget_oldest_packages(c, excess - freed)
		keep_idle(cache, c)
		freed += before - c.charged
	}
	return
}

@(private = "file")
take_idle_beyond_one :: proc(cache: ^Cache) -> ^Program {
	sync.guard(&cache.mutex)
	if len(cache.idle) <= 1 {
		return nil
	}
	return remove_idle(cache, least_wanted(cache.idle[:]))
}

@(private)
take_table :: proc(cache: ^Cache, file: ^syntax.File) -> ^Declaration_Table {
	if table := find_table(cache, file.id); table != nil {
		return table
	}
	if cache.shared != nil {
		if table := find_table(cache.shared, file.id); table != nil {
			return table
		}
	}
	table := remember_table(cache, file)
	machine.balance(cache.account)
	return table
}

@(private = "file")
remember_table :: proc(cache: ^Cache, file: ^syntax.File) -> ^Declaration_Table {
	table := create_table(&cache.tables, file)
	trace.begin("sema: lock cache")
	sync.guard(&cache.mutex)
	trace.end()
	if winner, is_known := cache.known[file.id]; is_known {
		release_table(table)
		return retain_table(winner.table)
	}
	if newest, has_newest := cache.newest[file.path]; has_newest {
		forget_table(cache, newest)
	}
	known := new(Known_Table, cache.allocator)
	known.table = table
	known.id = file.id
	cache.known[file.id] = known
	link_latest(cache, known)
	cache.newest[table.path] = file.id
	add_table_memory(cache, memory_of_table(table))
	retain_table(table)
	for cache.account == nil && cache.table_memory > cache.table_budget && len(cache.known) > 0 {
		forget_least_used(cache)
	}
	return table
}

@(private = "file")
add_table_memory :: proc(cache: ^Cache, bytes: int) {
	cache.table_memory += bytes
	machine.charge(cache.account, .Table, bytes)
}

remembered_tables :: proc(cache: ^Cache) -> int {
	sync.guard(&cache.mutex)
	return len(cache.known)
}

remembered_declarations :: proc(cache: ^Cache) -> int {
	sync.guard(&cache.mutex)
	return cache.table_memory
}

@(private = "file")
memory_of_table :: proc(table: ^Declaration_Table) -> int {
	return int(virtual.arena_total_used(table.arena))
}

@(private)
retain_table :: proc(table: ^Declaration_Table) -> ^Declaration_Table {
	sync.atomic_add(&table.reference_count, 1)
	return table
}

@(private)
release_table :: proc(table: ^Declaration_Table) {
	if sync.atomic_sub(&table.reference_count, 1) == 1 {
		arenas.release(table.pool, table.arena)
	}
}

@(private = "file")
find_table :: proc(cache: ^Cache, id: syntax.File_Id) -> ^Declaration_Table {
	trace.begin("sema: lock cache")
	sync.guard(&cache.mutex)
	trace.end()
	known := cache.known[id]
	if known == nil {
		return nil
	}
	if known != cache.latest {
		unlink(cache, known)
		link_latest(cache, known)
	}
	return retain_table(known.table)
}

@(private = "file")
link_latest :: proc(cache: ^Cache, known: ^Known_Table) {
	known.older, known.newer = cache.latest, nil
	if cache.latest != nil {
		cache.latest.newer = known
	} else {
		cache.oldest = known
	}
	cache.latest = known
}

@(private = "file")
unlink :: proc(cache: ^Cache, known: ^Known_Table) {
	if known.older != nil {
		known.older.newer = known.newer
	} else {
		cache.oldest = known.newer
	}
	if known.newer != nil {
		known.newer.older = known.older
	} else {
		cache.latest = known.older
	}
}

@(private = "file")
forget_least_used :: proc(cache: ^Cache) {
	forget_table(cache, cache.oldest.id)
}

@(private = "file")
forget_table :: proc(cache: ^Cache, id: syntax.File_Id) {
	known := cache.known[id]
	table := known.table
	add_table_memory(cache, -memory_of_table(table))
	unlink(cache, known)
	delete_key(&cache.known, id)
	delete_key(&cache.newest, table.path)
	release_table(table)
	free(known, cache.allocator)
}

@(private = "file")
create_table :: proc(pool: ^arenas.Pool, file: ^syntax.File) -> ^Declaration_Table {
	trace.zone("sema: create table", file.path)
	arena := arenas.acquire(pool)
	allocator := virtual.arena_allocator(arena)
	table := new(Declaration_Table, allocator)
	table.arena = arena
	table.path = clone_string(file.path, allocator)
	table.pool = pool
	table.reference_count = 1
	collect_declarations(&table.declarations, file, allocator)
	return table
}
