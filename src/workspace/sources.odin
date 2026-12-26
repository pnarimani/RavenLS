package workspace

import "../arenas"
import "../syntax"
import "../trace"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"

DEFAULT_SOURCE_BUDGET :: 256 << 20

@(private = "file")
GROWTH_BETWEEN_SEARCHES :: 16
@(private = "file")
FILES_IN_BATCH :: 16

Root_Alias :: struct {
	given:     string,
	canonical: string,
}

Sources :: struct {
	pool:       ^arenas.Pool,
	budget:     int,
	mutex:      sync.Mutex,
	aliases:    [dynamic]Root_Alias,
	renames:    int,
	files:      map[string]^Source,
	oldest:     ^Source,
	newest:     ^Source,
	loaded:     int,
	searches:   int,
	full_until: int,
	changes:    map[string]int,
	edits:      Edits,
}

Edits :: struct {
	beneath: ^Sources,
	data:    rawptr,
	create:  proc(data: rawptr, pool: ^arenas.Pool, path: string) -> ^syntax.File,
}

limit_sources :: proc(sources: ^Sources, budget: int) {
	sync.guard(&sources.mutex)
	sources.budget = budget
	sources.full_until = 0
}

@(private)
Source :: struct {
	file:   ^syntax.File,
	stamp:  Stamp,
	racy:   bool,
	memory: int,
	older:  ^Source,
	newer:  ^Source,
}

@(private = "file")
Surplus :: struct {
	files: [FILES_IN_BATCH]^syntax.File,
	count: int,
}

init_sources :: proc(sources: ^Sources, pool: ^arenas.Pool, budget := DEFAULT_SOURCE_BUDGET, allocator := context.allocator) {
	sources.pool = pool
	sources.budget = budget
	sources.files = make(map[string]^Source, allocator)
	sources.aliases = make([dynamic]Root_Alias, allocator)
	sources.changes = make(map[string]int, allocator)
}

destroy_sources :: proc(sources: ^Sources) {
	forget_every_source(sources)
	delete(sources.files)
	forget_aliases(sources)
	delete(sources.aliases)
	for directory in sources.changes {
		delete(directory, sources.changes.allocator)
	}
	delete(sources.changes)
}

use_aliases :: proc(sources: ^Sources, aliases: []Root_Alias) {
	sync.guard(&sources.mutex)
	if slice.equal(sources.aliases[:], aliases) {
		return
	}
	forget_aliases(sources)
	for alias in aliases {
		append(&sources.aliases, Root_Alias{strings.clone(alias.given, sources.aliases.allocator), strings.clone(alias.canonical, sources.aliases.allocator)})
	}
	sources.renames += 1
	forget_every_source(sources)
}

@(private = "file")
forget_every_source :: proc(sources: ^Sources) {
	for _, source in sources.files {
		syntax.release(source.file)
		free(source, sources.files.allocator)
	}
	clear(&sources.files)
	sources.oldest, sources.newest = nil, nil
	sources.loaded = 0
	sources.full_until = 0
}

@(private = "file")
forget_aliases :: proc(sources: ^Sources) {
	for alias in sources.aliases {
		delete(alias.given, sources.aliases.allocator)
		delete(alias.canonical, sources.aliases.allocator)
	}
	clear(&sources.aliases)
}

load_source :: proc(sources: ^Sources, path: string) -> ^syntax.File {
	trace.zone("workspace: load source", path)
	if sources.edits.beneath != nil {
		return load_edited(sources, path)
	}
	stamp, exists := stamp_of(path)
	if !exists {
		forget_missing_source(sources, path)
		return nil
	}

	renames: int
	{
		trace.begin("workspace: lock sources")
		sync.guard(&sources.mutex)
		trace.end()
		if file := find_current(sources, path, stamp); file != nil {
			return syntax.retain(file)
		}
		renames = sources.renames
	}
	read_at := read_clock()
	file := read_from_disk(sources.pool, path, uri_in_editor(sources, path, context.temp_allocator))
	if file == nil {
		return nil
	}
	syntax.skip_bodies(file)

	surplus: Surplus
	defer release_surplus(&surplus)
	trace.begin("workspace: lock sources")
	sync.guard(&sources.mutex)
	trace.end()
	if sources.renames != renames {
		return file
	}
	if winner := find_current(sources, path, stamp); winner != nil {
		syntax.release(file)
		return syntax.retain(winner)
	}
	if known := sources.files[path]; known != nil && known.racy && known.file.text == file.text {
		unlink(sources, known)
		link_as_newest(sources, known)
		known.stamp = stamp
		known.racy = is_racy(stamp, read_at)
		syntax.release(file)
		return syntax.retain(known.file)
	}
	if path in sources.files {
		record_change(sources, path)
	}
	remove_source(sources, path)
	keep_source(sources, file, stamp, is_racy(stamp, read_at), &surplus)
	return syntax.retain(file)
}

@(private = "file")
load_edited :: proc(sources: ^Sources, path: string) -> ^syntax.File {
	{
		sync.guard(&sources.mutex)
		if file := find_current(sources, path, {}); file != nil {
			return syntax.retain(file)
		}
	}
	file := sources.edits.create(sources.edits.data, sources.pool, path)
	if file == nil {
		return load_source(sources.edits.beneath, path)
	}
	syntax.skip_bodies(file)
	surplus: Surplus
	defer release_surplus(&surplus)
	sync.guard(&sources.mutex)
	keep_source(sources, file, {}, false, &surplus)
	return syntax.retain(file)
}

@(private = "file")
keep_source :: proc(sources: ^Sources, file: ^syntax.File, stamp: Stamp, racy: bool, surplus: ^Surplus) {
	source := new(Source, sources.files.allocator)
	source.file = file
	source.stamp = stamp
	source.racy = racy
	sources.files[file.path] = source
	link_as_newest(sources, source)
	measure_source(sources, source)
	evict_least_used(sources, file, surplus)
}

return_source :: proc(sources: ^Sources, file: ^syntax.File) {
	surplus: Surplus
	defer release_surplus(&surplus)
	trace.begin("workspace: lock sources")
	sync.guard(&sources.mutex)
	trace.end()
	source := sources.files[file.path]
	is_known := source != nil && source.file == file
	if !is_known && sources.edits.beneath != nil {
		return_source(sources.edits.beneath, file)
		return
	}
	if is_known {
		measure_source(sources, source)
	}
	syntax.release(file)
	if is_known {
		if !syntax.is_shared(file) {
			sources.full_until = 0
		}
		evict_least_used(sources, file, &surplus)
	}
}

forget_source :: proc(sources: ^Sources, path: string) {
	file: ^syntax.File
	{
		sync.guard(&sources.mutex)
		record_change(sources, path)
		file = take_source(sources, path)
	}
	if file != nil {
		syntax.release(file)
	}
}

@(private = "file")
forget_missing_source :: proc(sources: ^Sources, path: string) {
	sync.guard(&sources.mutex)
	if path in sources.files {
		record_change(sources, path)
		remove_source(sources, path)
	}
}

changes_in :: proc(sources: ^Sources, directory: string) -> int {
	if sources.edits.beneath != nil {
		return changes_in(sources.edits.beneath, directory)
	}
	sync.guard(&sources.mutex)
	return sources.changes[directory] + sources.renames
}

is_source_loaded :: proc(sources: ^Sources, path: string) -> bool {
	sync.guard(&sources.mutex)
	return path in sources.files
}

loaded_memory :: proc(sources: ^Sources) -> int {
	sync.guard(&sources.mutex)
	return sources.loaded
}

uri_in_editor :: proc(sources: ^Sources, path: string, allocator := context.allocator) -> string {
	sync.guard(&sources.mutex)
	for alias in sources.aliases {
		if given, is_moved := move_path(path, alias.canonical, alias.given, context.temp_allocator); is_moved {
			return uri_from_path(given, allocator)
		}
	}
	return uri_from_path(path, allocator)
}

directory_in_editor :: proc(sources: ^Sources, settings: ^Settings, file: ^syntax.File, allocator := context.allocator) -> string {
	given, is_file := path_from_uri(file.uri, context.temp_allocator)
	if is_file && given != file.path {
		spelled := with_canonical_root(sources, given, context.temp_allocator)
		for root in settings.roots {
			if is_inside(spelled, root) {
				return directory_of(strings.clone(spelled, allocator))
			}
		}
	}
	return directory_of(file.path)
}

@(private = "file")
with_canonical_root :: proc(sources: ^Sources, path: string, allocator := context.allocator) -> string {
	sync.guard(&sources.mutex)
	for alias in sources.aliases {
		if canonical, is_moved := move_path(path, alias.given, alias.canonical, allocator); is_moved {
			return canonical
		}
	}
	return path
}

@(private = "file")
move_path :: proc(path, from, to: string, allocator := context.allocator) -> (moved: string, ok: bool) {
	rest := inside_of(path, from) or_return
	needs_separator := rest != "" && !is_slash(to[len(to) - 1])
	return strings.concatenate({to, os.Path_Separator_String if needs_separator else "", rest}, allocator), true
}

@(private = "file")
record_change :: proc(sources: ^Sources, path: string) {
	directory := os.dir(path)
	count := &sources.changes[directory]
	if count == nil {
		sources.changes[strings.clone(directory, sources.changes.allocator)] = 1
	} else {
		count^ += 1
	}
}

@(private = "file")
find_current :: proc(sources: ^Sources, path: string, stamp: Stamp) -> ^syntax.File {
	source := sources.files[path]
	if source == nil || source.stamp != stamp || source.racy {
		return nil
	}
	unlink(sources, source)
	link_as_newest(sources, source)
	return source.file
}

@(private = "file")
measure_source :: proc(sources: ^Sources, source: ^Source) {
	memory := syntax.memory_of(source.file)
	sources.loaded += memory - source.memory
	source.memory = memory
}

@(private = "file")
remove_source :: proc(sources: ^Sources, path: string) {
	if file := take_source(sources, path); file != nil {
		syntax.release(file)
	}
}

@(private = "file")
take_source :: proc(sources: ^Sources, path: string) -> ^syntax.File {
	source := sources.files[path]
	if source == nil {
		return nil
	}
	file := source.file
	delete_key(&sources.files, path)
	unlink(sources, source)
	sources.loaded -= source.memory
	free(source, sources.files.allocator)
	return file
}

@(private = "file")
link_as_newest :: proc(sources: ^Sources, source: ^Source) {
	source.older, source.newer = sources.newest, nil
	if sources.newest != nil {
		sources.newest.newer = source
	} else {
		sources.oldest = source
	}
	sources.newest = source
}

@(private = "file")
unlink :: proc(sources: ^Sources, source: ^Source) {
	if source.older != nil {
		source.older.newer = source.newer
	} else {
		sources.oldest = source.newer
	}
	if source.newer != nil {
		source.newer.older = source.older
	} else {
		sources.newest = source.older
	}
	source.older, source.newer = nil, nil
}

trim_sources :: proc(sources: ^Sources) {
	trace.zone("workspace: trim sources")
	{
		sync.guard(&sources.mutex)
		sources.full_until = 0
	}
	is_done := false
	for !is_done {
		surplus: Surplus
		{
			sync.guard(&sources.mutex)
			evict_least_used(sources, nil, &surplus)
		}
		release_surplus(&surplus)
		is_done = surplus.count < FILES_IN_BATCH
	}
}

@(private = "file")
release_surplus :: proc(surplus: ^Surplus) {
	for file in surplus.files[:surplus.count] {
		syntax.release(file)
	}
}

@(private = "file")
evict_least_used :: proc(sources: ^Sources, newest: ^syntax.File, surplus: ^Surplus) {
	for surplus.count < FILES_IN_BATCH && sources.loaded > max(sources.budget, sources.full_until) {
		trace.zone("workspace: evict least used")
		sources.searches += 1
		unused := find_oldest_unused(sources, newest)
		if unused == nil {
			sources.full_until = sources.loaded + sources.budget / GROWTH_BETWEEN_SEARCHES
			return
		}
		surplus.files[surplus.count] = take_source(sources, unused.file.path)
		surplus.count += 1
	}
}

@(private = "file")
find_oldest_unused :: proc(sources: ^Sources, newest: ^syntax.File) -> ^Source {
	for _ in 0 ..< len(sources.files) {
		source := sources.oldest
		if source.file != newest && !syntax.is_shared(source.file) {
			return source
		}
		unlink(sources, source)
		link_as_newest(sources, source)
	}
	return nil
}

source_budget :: proc(sources: ^Sources) -> int {
	sync.guard(&sources.mutex)
	return sources.budget
}
