package usages

import "../arenas"
import "../index"
import "../request"
import "../sema"
import "../snapshot"
import "../syntax"
import "../workspace"
import "base:runtime"
import "core:os"
import "core:strings"

@(private, rodata)
OTHER_TARGETS := []string {
	"windows_amd64",
	"linux_amd64",
	"darwin_arm64",
	"js_wasm32",
	"freebsd_amd64",
	"openbsd_amd64",
	"netbsd_amd64",
	"wasi_wasm32",
	"orca_wasm32",
	"linux_arm64",
	"darwin_amd64",
	"linux_i386",
	"windows_i386",
	"linux_arm32",
	"linux_riscv64",
	"freestanding_amd64_sysv",
	"freestanding_wasm32",
	"js_wasm64p32",
	"freestanding_arm64",
	"freestanding_riscv64",
}

WORLD_BUDGET :: 32 << 20

WORLD_TABLE_BUDGET :: 4 << 20

HELD_BUDGET :: 32 << 20

KEPT_BUDGET :: 16 << 20

@(private)
MAX_WORLDS :: 2

@(private, rodata)
USUAL_TARGETS := []string{"windows_amd64", "linux_amd64", "darwin_arm64", "js_wasm32"}

@(private)
World :: struct {
	settings: workspace.Settings,
	pool:     arenas.Pool,
	view:     snapshot.View,
	files:    snapshot.Request_Files,
	cache:    sema.Cache,
	session:  sema.Session,
	load:     Load,
}

@(private)
world_for :: proc(search: ^Search, target: workspace.Target) -> ^World {
	for world in search.worlds {
		if world.settings.target == target {
			return world
		}
	}
	world := create_world(search.view, target, search.ctx)
	append(&search.worlds, world)
	return world
}

@(private)
create_world :: proc(view: ^snapshot.View, target: workspace.Target, ctx: ^request.Context) -> ^World {
	world := new(World)
	world.settings = view.settings^
	world.settings.target = target
	world.settings.reference_count = 1
	arenas.init(&world.pool, workspace.LISTINGS_ARENA_LIMITS, runtime.heap_allocator())
	open_paths := make([]string, len(ctx.view.open_files), context.temp_allocator)
	for file, i in ctx.view.open_files {
		open_paths[i] = file.path
	}
	world.view = view^
	world.view.settings = &world.settings
	world.view.listings = workspace.create_listings(&world.pool, target, open_paths)
	world.files = snapshot.begin_files(&world.view, runtime.heap_allocator())
	sema.init_cache(&world.cache, WORLD_TABLE_BUDGET, budget = WORLD_BUDGET, allocator = runtime.heap_allocator())
	world.session = sema.begin(&world.files, &world.cache, &ctx.cancellation)
	return world
}

@(private)
destroy_world :: proc(world: ^World) {
	sema.end(&world.session)
	snapshot.end_files(&world.files)
	sema.destroy_cache(&world.cache)
	workspace.release_listings(world.view.listings)
	arenas.destroy(&world.pool)
}

session_for :: proc(search: ^Search, file: ^syntax.File) -> ^sema.Session {
	if search.uses_one_target || index.is_active(file, search.view.settings.target) {
		return search.resolver
	}
	for name in OTHER_TARGETS {
		target := workspace.parse_target(name) or_continue
		if search.uses_one_target || index.is_active(file, target) {
			return &world_for(search, target).session
		}
	}
	return search.resolver
}

@(private)
resolve_in_other_worlds :: proc(search: ^Search, file: ^syntax.File, occurrence: ^sema.Occurrence) -> ^sema.Session {
	for name in USUAL_TARGETS {
		target := workspace.parse_target(name) or_continue
		if target.os == search.view.settings.target.os || !index.is_active(file, target) {
			continue
		}
		session := &world_for(search, target).session
		found := sema.occurrence_at(session, file, occurrence.start, context.temp_allocator) or_continue
		if found.symbol != nil {
			occurrence^ = found
			return session
		}
	}
	return nil
}

@(private)
Load :: struct {
	directory: string,
	limit:     int,
	files:     int,
	bytes:     int,
	was_trimmed: bool,
}

FILES_BETWEEN_MEASURES :: 32

BYTES_BETWEEN_MEASURES :: 256 << 10

@(private = "file")
trim_session :: proc(session: ^sema.Session, load: ^Load, path: string, size: int) {
	directory := os.dir(path)
	is_same_package := directory == load.directory
	if !is_same_package {
		load.directory = strings.clone(directory)
		load.limit = HELD_BUDGET
	}
	load.files += 1
	load.bytes += size
	is_first_after_trim := is_same_package && load.was_trimmed
	if load.files < FILES_BETWEEN_MEASURES && load.bytes < BYTES_BETWEEN_MEASURES && !is_first_after_trim {
		return
	}
	load.files, load.bytes, load.was_trimmed = 0, 0, false
	held := sema.memory_held(session)
	if is_first_after_trim {
		load.limit = max(HELD_BUDGET, held + KEPT_BUDGET)
	}
	if held > load.limit {
		sema.trim(session, KEPT_BUDGET)
		load.was_trimmed = true
	}
}

trim :: proc(search: ^Search, file: ^syntax.File) {
	if file == nil {
		return
	}
	path, size := strings.clone(file.path, context.temp_allocator), len(file.text)
	trim_session(search.resolver, &search.load, path, size)
	for len(search.worlds) > MAX_WORLDS {
		destroy_world(search.worlds[0])
		ordered_remove(&search.worlds, 0)
	}
	for world in search.worlds {
		trim_session(&world.session, &world.load, path, size)
	}
}

release_packages :: proc(search: ^Search) {
	sema.trim(search.resolver, 0)
	for world in search.worlds {
		destroy_world(world)
	}
	clear(&search.worlds)
	search.load = {}
}

Resolved :: struct {
	using occurrence: sema.Occurrence,
	session:          ^sema.Session,
}

occurrences_in :: proc(search: ^Search, file: ^syntax.File, session: ^sema.Session, word: string) -> []Resolved {
	found := sema.occurrences_of(session, file, word, context.temp_allocator)
	resolved := make([]Resolved, len(found), context.temp_allocator)
	for occurrence, i in found {
		resolved[i] = {occurrence, session}
		if occurrence.symbol == nil && session == search.resolver && is_conditional(occurrence.path) {
			if other := resolve_in_other_worlds(search, file, &resolved[i]); other != nil {
				resolved[i].session = other
			}
		}
	}
	return resolved
}
