package sema

import "../arenas"
import "../syntax"
import "core:mem/virtual"
import "core:odin/ast"
import "core:strings"
import "core:sync"

CACHE_CAPACITY :: 512

SCOPE_ARENA_LIMITS :: arenas.Limits {
	kind       = .Growing,
	reserve    = 32 << 10,
	keep_bytes = 32 << 10,
	max_free   = 32,
}

Scope :: struct {
	declarations:    map[string]int,
	arena:           ^virtual.Arena,
	pool:            ^arenas.Pool,
	reference_count: int,
}

Cache :: struct {
	pool:     arenas.Pool,
	capacity: int,
	mutex:    sync.Mutex,
	scopes:   map[syntax.File_Id]Cached_Scope,
	clock:    int,
}

@(private)
Cached_Scope :: struct {
	scope:     ^Scope,
	last_used: int,
}

init_cache :: proc(cache: ^Cache, capacity := CACHE_CAPACITY, allocator := context.allocator) {
	arenas.init(&cache.pool, SCOPE_ARENA_LIMITS, allocator)
	cache.capacity = capacity
	cache.scopes = make(map[syntax.File_Id]Cached_Scope, allocator)
}

destroy_cache :: proc(cache: ^Cache) {
	for _, cached in cache.scopes {
		release_scope(cached.scope)
	}
	delete(cache.scopes)
	arenas.destroy(&cache.pool)
}

@(private)
take_scope :: proc(cache: ^Cache, file: ^syntax.File) -> ^Scope {
	if scope := find_scope(cache, file.id); scope != nil {
		return scope
	}
	scope := create_scope(&cache.pool, file)
	sync.guard(&cache.mutex)
	if winner, is_known := cache.scopes[file.id]; is_known {
		release_scope(scope)
		return retain_scope(winner.scope)
	}
	if len(cache.scopes) >= cache.capacity {
		forget_least_used(cache)
	}
	cache.clock += 1
	cache.scopes[file.id] = {scope, cache.clock}
	return retain_scope(scope)
}

@(private)
retain_scope :: proc(scope: ^Scope) -> ^Scope {
	sync.atomic_add(&scope.reference_count, 1)
	return scope
}

@(private)
release_scope :: proc(scope: ^Scope) {
	if sync.atomic_sub(&scope.reference_count, 1) == 1 {
		arenas.release(scope.pool, scope.arena)
	}
}

@(private = "file")
find_scope :: proc(cache: ^Cache, id: syntax.File_Id) -> ^Scope {
	sync.guard(&cache.mutex)
	cached := &cache.scopes[id]
	if cached == nil {
		return nil
	}
	cache.clock += 1
	cached.last_used = cache.clock
	return retain_scope(cached.scope)
}

@(private = "file")
forget_least_used :: proc(cache: ^Cache) {
	oldest: syntax.File_Id
	oldest_use := max(int)
	for id, cached in cache.scopes {
		if cached.last_used < oldest_use {
			oldest, oldest_use = id, cached.last_used
		}
	}
	release_scope(cache.scopes[oldest].scope)
	delete_key(&cache.scopes, oldest)
}

@(private = "file")
create_scope :: proc(pool: ^arenas.Pool, file: ^syntax.File) -> ^Scope {
	arena := arenas.acquire(pool)
	context.allocator = virtual.arena_allocator(arena)
	scope := new(Scope)
	scope.arena = arena
	scope.pool = pool
	scope.reference_count = 1
	scope.declarations = make(map[string]int)
	add_declarations(&scope.declarations, syntax.tree(file).decls[:])
	return scope
}

@(private = "file")
add_declarations :: proc(declarations: ^map[string]int, statements: []^ast.Stmt) {
	for statement in statements {
		add_declaration(declarations, statement)
	}
}

@(private = "file")
add_declaration :: proc(declarations: ^map[string]int, statement: ^ast.Stmt) {
	if statement == nil {
		return
	}
	#partial switch found in statement.derived {
	case ^ast.Value_Decl:
		for name in found.names {
			if ident, is_ident := name.derived.(^ast.Ident); is_ident && ident.name not_in declarations {
				declarations[strings.clone(ident.name)] = ident.pos.offset
			}
		}
	case ^ast.Foreign_Block_Decl:
		add_declaration(declarations, found.body)
	case ^ast.When_Stmt:
		add_declaration(declarations, found.body)
		add_declaration(declarations, found.else_stmt)
	case ^ast.Block_Stmt:
		add_declarations(declarations, found.stmts)
	}
}
