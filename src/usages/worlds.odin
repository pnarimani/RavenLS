package usages

import "../arenas"
import "../index"
import "../sema"
import "../snapshot"
import "../syntax"
import "../workspace"
import "base:runtime"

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

WORLD_BUDGET :: 48 << 20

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
}

@(private)
world_for :: proc(search: ^Search, target: workspace.Target) -> ^World {
	for world in search.worlds {
		if world.settings.target == target {
			return world
		}
	}
	view := search.ctx.view
	world := new(World)
	world.settings = view.settings^
	world.settings.target = target
	world.settings.reference_count = 1
	arenas.init(&world.pool, workspace.LISTINGS_ARENA_LIMITS, runtime.heap_allocator())
	open_paths := make([]string, len(view.open_files), context.temp_allocator)
	for file, i in view.open_files {
		open_paths[i] = file.path
	}
	world.view = view^
	world.view.settings = &world.settings
	world.view.listings = workspace.create_listings(&world.pool, target, open_paths)
	world.files = snapshot.begin_files(&world.view, runtime.heap_allocator())
	sema.init_cache(&world.cache, budget = WORLD_BUDGET, allocator = runtime.heap_allocator())
	world.session = sema.begin(&world.files, &world.cache, &search.ctx.cancellation)
	if len(search.worlds) == MAX_WORLDS {
		destroy_world(search.worlds[0])
		ordered_remove(&search.worlds, 0)
	}
	append(&search.worlds, world)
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
	ctx := search.ctx
	if index.is_active(file, ctx.view.settings.target) {
		return &ctx.resolver
	}
	for name in OTHER_TARGETS {
		target := workspace.parse_target(name) or_continue
		if index.is_active(file, target) {
			return &world_for(search, target).session
		}
	}
	return &ctx.resolver
}

@(private)
resolve_in_other_worlds :: proc(search: ^Search, file: ^syntax.File, occurrence: ^sema.Occurrence) -> ^sema.Session {
	for name in USUAL_TARGETS {
		target := workspace.parse_target(name) or_continue
		if target.os == search.ctx.view.settings.target.os || !index.is_active(file, target) {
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
trim_worlds :: proc(search: ^Search) {
	sema.trim(&search.ctx.resolver)
	for world in search.worlds {
		sema.trim(&world.session)
	}
}
