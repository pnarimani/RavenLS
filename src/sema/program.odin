package sema

import "../arenas"
import "../cancellation"
import "../index"
import "../snapshot"
import "../syntax"
import "../trace"
import "../workspace"
import "base:runtime"
import "core:hash/xxhash"
import "core:mem/virtual"
import "core:odin/ast"
import "core:os"
import "core:slice"
import "core:sync"
import "core:time"

PROGRAM_ARENA_LIMITS :: arenas.Limits {
	kind       = .Growing,
	reserve    = 64 << 10,
	keep_bytes = 1 << 20,
	max_free   = 32,
}

@(private)
VISITS_BETWEEN_CHECKS :: 64
RESOLVED_SHARE :: 5

@(private)
PACKAGE_OVERHEAD :: 32 << 10

@(private)
MAX_DEPTH :: 600

MAX_STEPS :: 20_000_000

@(private)
STEPS_PER_CANCELLATION_CHECK :: 256

Program :: struct {
	session:      ^Session,
	pool:         ^arenas.Pool,
	settings:     ^workspace.Settings,
	arena:        ^virtual.Arena,
	allocator:    runtime.Allocator,
	heap:         runtime.Allocator,
	packages:     map[string]^Package,
	universe:     map[string]^Symbol,
	runtime:      ^Package,
	intrinsics:   ^Package,
	builtin:      ^Package,
	owner:        ^Package,
	scratch:      Package,
	depth:        int,
	visited:      int,
	idle_memory: int,
	steps:        int,
	clock:        int,
	depth_limit:  int,
	resolving:    ^Symbol,
	blocked:      ^Symbol,
	is_retrying:  bool,
	is_too_deep:  bool,
	is_aborted:   bool,
	is_undecided: bool,
	spelling:     ^Spelling,
	shows_aliases: bool,
}

@(private)
Activity :: enum u8 {
	Unknown,
	Evaluating,
	Active,
	Inactive,
}

Package_File :: struct {
	package_:   ^Package,
	file:       ^syntax.File,
	table:      ^Declaration_Table,
	scope:      ^Scope,
	symbols:    []^Symbol,
	conditions: []Activity,
	is_built:   bool,
}

@(private)
Method_Place :: struct {
	file:  ^Package_File,
	index: int,
}

Package :: struct {
	directory:    string,
	paths:        []string,
	files:        []Package_File,
	arena:        ^virtual.Arena,
	allocator:    runtime.Allocator,
	names:        map[string]^Symbol,
	dependencies: [dynamic]^Package,
	memo:         map[^ast.Node]^Finding,
	scopes:       map[^ast.Node]^Scope,
	calls:        map[^ast.Node]^Call_Resolution,
	instances:    map[^Symbol][dynamic]^Instance,
	bodies:       map[^ast.Proc_Lit]^ast.Stmt,
	body_memory:  syntax.Body_Memory,
	methods:      map[string][dynamic]Method_Place,
	notes:        map[Note_Key]rawptr,
	stamp:        workspace.Stamp,
	knows_methods: bool,
	last_used:    int,
	sources:      []^syntax.File,
	checked_at:   time.Tick,
	changes:      int,
	has_open:     bool,
	projects:     u64,
	is_tagged:    bool,
	is_library:   bool,
	is_loaded:    bool,
	is_stale:     bool,
}

@(private)
create_program :: proc(pool: ^arenas.Pool, settings: ^workspace.Settings, heap: runtime.Allocator) -> ^Program {
	trace.zone("sema: create program")
	arena := arenas.acquire(pool)
	allocator := virtual.arena_allocator(arena)
	c := new(Program, allocator)
	c.heap = heap
	c.pool = pool
	c.arena = arena
	c.allocator = allocator
	c.settings = workspace.retain_settings(settings)
	c.packages = make(map[string]^Package, allocator)
	declare_universe(c)
	return c
}

@(private)
destroy_program :: proc(c: ^Program) {
	trace.zone("sema: destroy program")
	for _, package_ in c.packages {
		unload_package(c, package_)
	}
	arenas.release(c.pool, c.scratch.arena)
	workspace.release_settings(c.settings)
	arenas.release(c.pool, c.arena)
}

@(private)
begin_program :: proc(c: ^Program, session: ^Session) {
	trace.zone("sema: begin program")
	c.session = session
	c.depth = 0
	c.steps = 0
	c.visited = 0
	c.is_aborted = false
	c.is_too_deep = false
	c.is_retrying = false
	c.resolving = nil
	c.depth_limit = MAX_DEPTH
	c.clock += 1
	now := time.tick_now()
	trace.begin("sema: check packages")
	trace.note("sema: known packages", len(c.packages))
	for _, package_ in c.packages {
		package_.is_stale = package_.is_loaded && (!is_current(c, package_, now) || has_other_projects(c, package_))
	}
	trace.end()
	unload_stale_packages(c)
	trust_libraries(c)
	clear_scratch(c)
}

@(private = "file")
trust_libraries :: proc(c: ^Program) {
	trace.zone("sema: trust libraries")
	snapshot.forget_trusted_files(c.session.files)
	for _, package_ in c.packages {
		if package_.is_loaded && package_.is_library {
			snapshot.trust_files(c.session.files, package_.directory, package_.sources)
		}
	}
}

@(private = "file")
clear_scratch :: proc(c: ^Program) {
	if c.scratch.arena != nil {
		arenas.release(c.pool, c.scratch.arena)
	}
	c.scratch = {
		directory = "one request",
		arena     = arenas.acquire(c.pool),
	}
	c.scratch.allocator = virtual.arena_allocator(c.scratch.arena)
	c.scratch.instances = make(map[^Symbol][dynamic]^Instance, c.scratch.allocator)
	c.owner = &c.scratch
}

@(private = "file")
is_current :: proc(c: ^Program, package_: ^Package, now: time.Tick) -> bool {
	if is_trusted(c, package_, now) {
		return true
	}
	trace.zone("sema: compare files", package_.directory)
	changes, stamp := package_.changes, package_.stamp
	note_check(c, package_, now)
	is_reported := c.session.trusts_reports && !package_.is_library && changes == package_.changes && stamp == package_.stamp
	count := 0
	for path in snapshot.package_files(c.session.files.view, package_.directory) {
		file: ^syntax.File
		if is_reported && count < len(package_.files) && package_.files[count].file.path == path {
			open := snapshot.find_open_file(c.session.files.view, path)
			file = open if open != nil else package_.files[count].file
		} else {
			file = snapshot.hold_file(c.session.files, path)
		}
		if file == nil {
			continue
		}
		if count == len(package_.files) || package_.files[count].file != file {
			return false
		}
		count += 1
	}
	return count == len(package_.files)
}

@(private = "file")
is_trusted :: proc(c: ^Program, package_: ^Package, now: time.Tick) -> bool {
	if !package_.is_library || package_.has_open {
		return false
	}
	if time.tick_diff(package_.checked_at, now) >= c.session.cache.library_interval {
		return false
	}
	return !has_open_file(c, package_) && package_.changes == workspace.changes_in(c.session.files.view.sources, package_.directory)
}

@(private = "file")
note_check :: proc(c: ^Program, package_: ^Package, now: time.Tick) {
	package_.checked_at = now
	package_.changes = workspace.changes_in(c.session.files.view.sources, package_.directory)
	package_.has_open = has_open_file(c, package_)
	package_.stamp, _ = workspace.stamp_of(package_.directory)
}

@(private = "file")
has_open_file :: proc(c: ^Program, package_: ^Package) -> bool {
	for file in c.session.files.view.open_files {
		if workspace.is_inside(file.path, package_.directory) {
			return true
		}
	}
	return false
}

@(private = "file")
unload_stale_packages :: proc(c: ^Program) {
	trace.zone("sema: unload stale packages")
	spread := true
	for spread {
		spread = false
		is_universe_stale := c.runtime != nil && c.runtime.is_stale
		for _, package_ in c.packages {
			if package_.is_stale {
				continue
			}
			for dependency in package_.dependencies {
				package_.is_stale ||= dependency.is_stale
			}
			package_.is_stale ||= is_universe_stale
			spread ||= package_.is_stale
		}
	}
	for _, package_ in c.packages {
		if package_.is_stale {
			unload_package(c, package_)
		}
	}
}

@(private)
is_cancelled :: proc(c: ^Program) -> bool {
	if !c.is_aborted && cancellation.is_cancelled(c.session.token) {
		c.is_aborted = true
	}
	return c.is_aborted
}

@(private)
forget_unused_packages :: proc(c: ^Program, budget: int) {
	trace.zone("sema: forget unused packages")
	spread_use(c)
	for {
		usage := measure_packages(c)
		if usage.resolved > budget / RESOLVED_SHARE {
			forget_package(c, usage.largest)
		} else if usage.total > budget && usage.oldest.last_used != c.clock {
			forget_package(c, usage.oldest)
		} else {
			return
		}
	}
}

@(private)
make_room_while_visiting :: proc(c: ^Program) {
	c.visited += 1
	if c.visited % VISITS_BETWEEN_CHECKS == 0 {
		make_room(c)
	}
}

@(private = "file")
make_room :: proc(c: ^Program) {
	trace.zone("sema: make room")
	budget := budget_of(c.session)
	usage := measure_packages(c)
	forget_surplus_programs(c.session.cache, c, usage.total, budget)
	if usage.total <= budget {
		return
	}
	spread_use(c)
	is_changed := false
	for usage.total > budget && usage.oldest.last_used != c.clock {
		forget_package(c, usage.oldest)
		is_changed = true
		usage = measure_packages(c)
	}
	if is_changed {
		trust_libraries(c)
	}
}

@(private)
forget_surplus_programs :: proc(cache: ^Cache, running: ^Program = nil, running_memory := 0, budget: int) {
	for {
		surplus := take_surplus_program(cache, running, running_memory, budget)
		if surplus == nil {
			return
		}
		destroy_program(surplus)
	}
}

@(private = "file")
take_surplus_program :: proc(cache: ^Cache, running: ^Program, running_memory, budget: int) -> ^Program {
	sync.guard(&cache.mutex)
	is_newest_needed := running == nil
	if len(cache.idle) <= int(is_newest_needed) {
		return nil
	}
	total := running_memory
	for idle in cache.idle {
		total += idle.idle_memory
	}
	is_full := len(cache.idle) > cache.max_idle || total > budget && memory_of_programs(cache, running) > budget
	if !is_full {
		return nil
	}
	i := least_wanted(cache.idle[:])
	surplus := cache.idle[i]
	ordered_remove(&cache.idle, i)
	return surplus
}

@(private = "file")
least_wanted :: proc(idle: []^Program) -> int {
	newest_of_active := -1
	for c, i in idle {
		if c.settings.configuration_index == 0 {
			newest_of_active = i
		}
	}
	for c, i in idle {
		if c.settings.configuration_index == 0 && i != newest_of_active {
			return i
		}
	}
	for c, i in idle {
		if c.settings.configuration_index != 0 {
			return i
		}
	}
	return 0
}

@(private = "file")
memory_of_programs :: proc(cache: ^Cache, running: ^Program) -> (total: int) {
	counted := make(map[syntax.File_Id]struct {}, cache.allocator)
	defer delete(counted)
	if running != nil {
		total += count_new_memory(running, &counted)
	}
	for idle in cache.idle {
		total += count_new_memory(idle, &counted)
	}
	return
}

@(private = "file")
count_new_memory :: proc(c: ^Program, counted: ^map[syntax.File_Id]struct {}) -> (total: int) {
	for _, package_ in c.packages {
		if !package_.is_loaded {
			continue
		}
		total += resolved_memory(package_)
		for file in package_.files {
			if file.file.id not_in counted {
				counted[file.file.id] = {}
				total += syntax.memory_of(file.file)
			}
		}
	}
	return
}

@(private = "file")
Usage :: struct {
	total, resolved: int,
	oldest, largest: ^Package,
}

@(private = "file")
measure_packages :: proc(c: ^Program) -> (usage: Usage) {
	most := 0
	for _, package_ in c.packages {
		if !package_.is_loaded {
			continue
		}
		size := resolved_memory(package_)
		usage.resolved += size
		usage.total += size + file_memory(package_)
		if usage.oldest == nil || package_.last_used < usage.oldest.last_used {
			usage.oldest = package_
		}
		if size > most {
			usage.largest, most = package_, size
		}
	}
	return
}

@(private)
memory_of_packages :: proc(c: ^Program) -> int {
	return measure_packages(c).total
}

@(private = "file")
forget_package :: proc(c: ^Program, package_: ^Package) {
	trace.zone("sema: forget package", package_.directory)
	package_.is_stale = true
	unload_stale_packages(c)
}

@(private = "file")
spread_use :: proc(c: ^Program) {
	is_spreading := true
	for is_spreading {
		is_spreading = false
		for _, package_ in c.packages {
			for dependency in package_.dependencies {
				if dependency.last_used < package_.last_used {
					dependency.last_used = package_.last_used
					is_spreading = true
				}
			}
		}
	}
	for universal in ([]^Package{c.runtime, c.builtin, c.intrinsics}) {
		if universal != nil {
			universal.last_used = c.clock
		}
	}
}

@(private = "file")
resolved_memory :: proc(package_: ^Package) -> int {
	maps := runtime.map_total_allocation_size_from_value(package_.names)
	maps += runtime.map_total_allocation_size_from_value(package_.memo)
	maps += runtime.map_total_allocation_size_from_value(package_.scopes)
	maps += runtime.map_total_allocation_size_from_value(package_.calls)
	maps += runtime.map_total_allocation_size_from_value(package_.instances)
	maps += runtime.map_total_allocation_size_from_value(package_.bodies)
	maps += runtime.map_total_allocation_size_from_value(package_.methods)
	return int(virtual.arena_total_used(package_.arena)) + int(maps) + PACKAGE_OVERHEAD
}

@(private = "file")
file_memory :: proc(package_: ^Package) -> (total: int) {
	for file in package_.files {
		total += syntax.memory_of(file.file)
	}
	return
}

@(private)
unload_package :: proc(c: ^Program, package_: ^Package) {
	if package_.arena == nil {
		return
	}
	trace.zone("sema: unload package", package_.directory)
	for file in package_.files {
		release_table(file.table)
		syntax.release(file.file)
	}
	delete(package_.names)
	delete(package_.memo)
	delete(package_.scopes)
	delete(package_.calls)
	delete(package_.instances)
	delete(package_.bodies)
	delete(package_.methods)
	delete(package_.notes)
	arenas.release(c.pool, package_.arena)
	package_^ = {
		directory = package_.directory,
	}
}

@(private)
body_of :: proc(package_: ^Package, file: ^syntax.File, literal: ^ast.Proc_Lit) -> ^ast.Stmt {
	if !syntax.is_body_skipped(file, literal) {
		return literal.body
	}
	if body, is_known := package_.bodies[literal]; is_known {
		return body
	}
	body := syntax.parse_body(file, literal, &package_.body_memory, package_.allocator)
	package_.bodies[literal] = body
	return body
}

@(private)
bodies_of :: proc(package_: ^Package) -> syntax.Body_Finder {
	return {package_, proc(data: rawptr, file: ^syntax.File, literal: ^ast.Proc_Lit) -> ^ast.Stmt {
		return body_of((^Package)(data), file, literal)
	}}
}

@(private)
package_at :: proc(c: ^Program, directory: string) -> ^Package {
	if package_, is_known := c.packages[directory]; is_known {
		return package_
	}
	package_ := new(Package, c.allocator)
	package_.directory = clone_string(directory, c.allocator)
	c.packages[package_.directory] = package_
	return package_
}

@(private)
load_package :: proc(c: ^Program, package_: ^Package) {
	package_.last_used = c.clock
	if package_.is_loaded {
		return
	}
	trace.zone("sema: load package", package_.directory)
	make_room(c)
	package_.is_loaded = true
	package_.is_library = workspace.is_library(c.settings, package_.directory)
	note_check(c, package_, time.tick_now())
	package_.arena = arenas.acquire(c.pool)
	package_.allocator = virtual.arena_allocator(package_.arena)
	context.allocator = package_.allocator
	package_.dependencies = make([dynamic]^Package)
	package_.names = make(map[string]^Symbol, c.heap)
	package_.memo = make(map[^ast.Node]^Finding, c.heap)
	package_.scopes = make(map[^ast.Node]^Scope, c.heap)
	package_.calls = make(map[^ast.Node]^Call_Resolution, c.heap)
	package_.instances = make(map[^Symbol][dynamic]^Instance, c.heap)
	package_.bodies = make(map[^ast.Proc_Lit]^ast.Stmt, c.heap)
	package_.methods = make(map[string][dynamic]Method_Place, c.heap)
	package_.notes = make(map[Note_Key]rawptr, c.heap)

	trace.begin("sema: hold files")
	files := make([dynamic]Package_File)
	for path in snapshot.package_files(c.session.files.view, package_.directory) {
		file := snapshot.hold_file(c.session.files, path)
		if file == nil {
			continue
		}
		append(&files, Package_File{package_ = package_, file = syntax.retain(file)})
	}
	package_.files = files[:]
	package_.sources = make([]^syntax.File, len(files))
	for file, i in files {
		package_.sources[i] = file.file
	}
	trace.end()
	trace.note("sema: files of package", len(files))
	for &file in package_.files {
		file.scope = new(Scope)
		file.scope^ = {
			kind  = .File,
			owner = package_,
			file  = &file,
		}
		file.table = take_table(c.session.cache, file.file)
		file.symbols = make([]^Symbol, len(file.table.all))
		file.conditions = make([]Activity, len(file.table.conditions))
		package_.is_tagged ||= workspace.has_project_tag(syntax.tree(file.file).tags[:])
	}
	projects: []string
	if package_.is_tagged {
		projects = projects_of(c, package_)
		package_.projects = hash_of_projects(projects)
	}
	for &file in package_.files {
		file.is_built = workspace.belongs_to_target(os.base(file.file.path), syntax.tree(file.file).tags[:], c.settings.target, projects)
	}
}

@(private = "file")
projects_of :: proc(c: ^Program, package_: ^Package) -> []string {
	projects := make([dynamic]string, context.temp_allocator)
	if view := c.session.files.view; view.index != nil {
		for directory in index.programs_importing(view.index, package_.directory, context.temp_allocator) {
			append(&projects, workspace.project_name_of(directory))
		}
	}
	if declares_main(package_) {
		append(&projects, workspace.project_name_of(package_.directory))
	}
	slice.sort(projects[:])
	return slice.unique(projects[:])
}

@(private = "file")
declares_main :: proc(package_: ^Package) -> bool {
	for file in package_.files {
		for declaration in file.table.all {
			if declaration.name == "main" {
				return true
			}
		}
	}
	return false
}

@(private = "file")
hash_of_projects :: proc(projects: []string) -> (hash: u64) {
	for project in projects {
		hash = xxhash.XXH3_64(transmute([]byte)project, hash)
	}
	return
}

@(private = "file")
has_other_projects :: proc(c: ^Program, package_: ^Package) -> bool {
	return package_.is_tagged && package_.projects != hash_of_projects(projects_of(c, package_))
}

@(private)
file_in_program :: proc(c: ^Program, file: ^syntax.File) -> ^Package_File {
	package_ := package_at(c, directory_of(file.path))
	load_package(c, package_)
	for &candidate in package_.files {
		if candidate.file == file {
			return &candidate
		}
	}
	return nil
}

@(private)
directory_of :: proc(path: string) -> string {
	return os.dir(path)
}

@(private)
depend_on :: proc(package_, dependency: ^Package) {
	for known in package_.dependencies {
		if known == dependency {
			return
		}
	}
	append(&package_.dependencies, dependency)
}

@(private)
standard_package :: proc(c: ^Program, cached: ^^Package, path: string) -> ^Package {
	if cached^ == nil {
		directory, _ := workspace.resolve_import(c.settings, "", path, context.temp_allocator)
		cached^ = package_at(c, directory)
	}
	load_package(c, cached^)
	return cached^
}

@(private)
runtime_package :: proc(c: ^Program) -> ^Package {
	return standard_package(c, &c.runtime, "base:runtime")
}

@(private)
intrinsics_package :: proc(c: ^Program) -> ^Package {
	return standard_package(c, &c.intrinsics, "base:intrinsics")
}

@(private)
builtin_package :: proc(c: ^Program) -> ^Package {
	return standard_package(c, &c.builtin, "base:builtin")
}

@(private)
is_intrinsics :: proc(c: ^Program, package_: ^Package) -> bool {
	if c.intrinsics == nil {
		directory, _ := workspace.resolve_import(c.settings, "", "base:intrinsics", context.temp_allocator)
		c.intrinsics = package_at(c, directory)
	}
	return package_ == c.intrinsics
}

@(private)
begin_step :: proc(c: ^Program) -> bool {
	if c.is_aborted {
		return false
	}
	if c.depth >= c.depth_limit {
		c.is_aborted = true
		c.is_too_deep = true
		c.blocked = c.resolving
		return false
	}
	c.steps += 1
	is_checked := c.steps % STEPS_PER_CANCELLATION_CHECK == 0
	if c.steps > c.session.cache.step_limit || is_checked && cancellation.is_cancelled(c.session.token) {
		c.is_aborted = true
		return false
	}
	c.depth += 1
	return true
}

@(private)
skip_too_deep :: proc(c: ^Program) {
	if c.is_too_deep {
		c.is_too_deep = false
		c.is_aborted = false
	}
}

@(private)
end_step :: proc(c: ^Program) {
	c.depth -= 1
}

@(private)
clone_string :: proc(text: string, allocator: runtime.Allocator) -> string {
	bytes := make([]byte, len(text), allocator)
	copy(bytes, text)
	return string(bytes)
}
