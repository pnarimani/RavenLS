package workspace

import "../arenas"
import "../syntax"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"

DEFAULT_SOURCE_BUDGET :: 256 << 20

@(private = "file")
GROWTH_BETWEEN_SEARCHES :: 16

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
	files:      map[string]Source,
	loaded:     int,
	searches:   int,
	full_until: int,
	clock:      int,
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
	file:      ^syntax.File,
	stamp:     Stamp,
	memory:    int,
	last_used: int,
}

init_sources :: proc(sources: ^Sources, pool: ^arenas.Pool, budget := DEFAULT_SOURCE_BUDGET, allocator := context.allocator) {
	sources.pool = pool
	sources.budget = budget
	sources.files = make(map[string]Source, allocator)
	sources.aliases = make([dynamic]Root_Alias, allocator)
	sources.changes = make(map[string]int, allocator)
}

destroy_sources :: proc(sources: ^Sources) {
	for _, source in sources.files {
		syntax.release(source.file)
	}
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
	for _, source in sources.files {
		syntax.release(source.file)
	}
	clear(&sources.files)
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
		sync.guard(&sources.mutex)
		if file := find_current(sources, path, stamp); file != nil {
			return syntax.retain(file)
		}
		renames = sources.renames
	}
	file := read_from_disk(sources.pool, path, uri_in_editor(sources, path, context.temp_allocator))
	if file == nil {
		return nil
	}
	syntax.skip_bodies(file)

	sync.guard(&sources.mutex)
	if sources.renames != renames {
		return file
	}
	if winner := find_current(sources, path, stamp); winner != nil {
		syntax.release(file)
		return syntax.retain(winner)
	}
	if path in sources.files {
		record_change(sources, path)
	}
	remove_source(sources, path)
	keep_source(sources, file, stamp)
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
	sync.guard(&sources.mutex)
	keep_source(sources, file, {})
	return syntax.retain(file)
}

@(private = "file")
keep_source :: proc(sources: ^Sources, file: ^syntax.File, stamp: Stamp) {
	sources.clock += 1
	sources.files[file.path] = {file, stamp, 0, sources.clock}
	measure_source(sources, &sources.files[file.path])
	evict_least_used(sources, file)
}

return_source :: proc(sources: ^Sources, file: ^syntax.File) {
	sync.guard(&sources.mutex)
	source := &sources.files[file.path]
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
		evict_least_used(sources, file)
	}
}

forget_source :: proc(sources: ^Sources, path: string) {
	sync.guard(&sources.mutex)
	record_change(sources, path)
	remove_source(sources, path)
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
		if strings.has_prefix(path, alias.canonical) && (len(path) == len(alias.canonical) || path[len(alias.canonical)] == '/') {
			given := strings.concatenate({alias.given, path[len(alias.canonical):]}, context.temp_allocator)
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
		if is_inside(path, alias.given) {
			return strings.concatenate({alias.canonical, path[len(alias.given):]}, allocator)
		}
	}
	return path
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
	source := &sources.files[path]
	if source == nil || source.stamp != stamp {
		return nil
	}
	sources.clock += 1
	source.last_used = sources.clock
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
	if source, loaded := sources.files[path]; loaded {
		delete_key(&sources.files, path)
		sources.loaded -= source.memory
		syntax.release(source.file)
	}
}

@(private = "file")
evict_least_used :: proc(sources: ^Sources, newest: ^syntax.File) {
	for sources.loaded > max(sources.budget, sources.full_until) {
		sources.searches += 1
		oldest: Source
		for _, source in sources.files {
			if source.file != newest && !syntax.is_shared(source.file) && (oldest.file == nil || source.last_used < oldest.last_used) {
				oldest = source
			}
		}
		if oldest.file == nil {
			sources.full_until = sources.loaded + sources.budget / GROWTH_BETWEEN_SEARCHES
			return
		}
		remove_source(sources, oldest.file.path)
	}
}
