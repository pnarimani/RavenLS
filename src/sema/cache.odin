package sema

import "../arenas"
import "../syntax"
import "../trace"
import "../workspace"
import "base:runtime"
import "core:mem/virtual"
import "core:sync"
import "core:time"

TABLE_BUDGET :: 64 << 20
MAX_IDLE_PROGRAMS :: 2
PROGRAM_BUDGET :: 512 << 20
LIBRARY_INTERVAL :: 5 * time.Second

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
	known:            map[syntax.File_Id]Known_Table,
	newest:           map[string]syntax.File_Id,
	idle:             [dynamic]^Program,
	table_budget:     int,
	table_memory:     int,
	budget:           int,
	max_idle:         int,
	step_limit:       int,
	library_interval: time.Duration,
	clock:            int,
	lent:             int,
	ahead:            Ahead,
	returned:         sync.Cond,
}

@(private)
Known_Table :: struct {
	table:     ^Declaration_Table,
	last_used: int,
}

@(private)
Declaration_Table :: struct {
	using declarations: Declarations,
	path:               string,
	arena:              ^virtual.Arena,
	pool:               ^arenas.Pool,
	reference_count:    int,
}

init_cache :: proc(cache: ^Cache, table_budget := TABLE_BUDGET, budget := PROGRAM_BUDGET, allocator := context.allocator) {
	arenas.init(&cache.tables, TABLE_ARENA_LIMITS, allocator)
	arenas.init(&cache.programs, PROGRAM_ARENA_LIMITS, allocator)
	cache.allocator = allocator
	cache.table_budget = table_budget
	cache.budget = budget
	cache.max_idle = MAX_IDLE_PROGRAMS
	cache.step_limit = MAX_STEPS
	cache.library_interval = LIBRARY_INTERVAL
	cache.known = make(map[syntax.File_Id]Known_Table, allocator)
	cache.newest = make(map[string]syntax.File_Id, allocator)
	cache.idle = make([dynamic]^Program, allocator)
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
			if cache.table_memory <= cache.table_budget || len(cache.known) == 0 {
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
	return pop_idle_locked(cache, settings)
}

@(private)
pop_idle_locked :: proc(cache: ^Cache, settings: ^workspace.Settings) -> ^Program {
	#reverse for c, i in cache.idle {
		if settings == nil || c.settings == settings {
			ordered_remove(&cache.idle, i)
			return c
		}
	}
	return nil
}

@(private)
take_program :: proc(cache: ^Cache, session: ^Session) -> ^Program {
	trace.zone("sema: take program")
	settings := session.files.view.settings
	c := borrow_program(cache, settings)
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
	token := c.session.token
	c.session = nil
	keep_idle(cache, c)
	note_returned(cache, token)
	forget_surplus_programs(cache, budget = shared)
	if room_in(cache) < shared {
		trim_cache(cache)
	}
}

@(private = "file")
keep_idle :: proc(cache: ^Cache, c: ^Program) {
	c.idle_memory = memory_of_packages(c)
	trace.begin("sema: lock cache")
	sync.guard(&cache.mutex)
	trace.end()
	append(&cache.idle, c)
}

@(private)
take_table :: proc(cache: ^Cache, file: ^syntax.File) -> ^Declaration_Table {
	if table := find_table(cache, file.id); table != nil {
		return table
	}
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
	cache.clock += 1
	cache.known[file.id] = {table, cache.clock}
	cache.newest[table.path] = file.id
	cache.table_memory += memory_of_table(table)
	retain_table(table)
	for cache.table_memory > cache.table_budget && len(cache.known) > 0 {
		forget_least_used(cache)
	}
	return table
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
	known := &cache.known[id]
	if known == nil {
		return nil
	}
	cache.clock += 1
	known.last_used = cache.clock
	return retain_table(known.table)
}

@(private = "file")
forget_least_used :: proc(cache: ^Cache) {
	oldest: syntax.File_Id
	oldest_use := max(int)
	for id, known in cache.known {
		if known.last_used < oldest_use {
			oldest, oldest_use = id, known.last_used
		}
	}
	forget_table(cache, oldest)
}

@(private = "file")
forget_table :: proc(cache: ^Cache, id: syntax.File_Id) {
	table := cache.known[id].table
	cache.table_memory -= memory_of_table(table)
	delete_key(&cache.known, id)
	delete_key(&cache.newest, table.path)
	release_table(table)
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
