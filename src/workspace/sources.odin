package workspace

import "../arenas"
import "../syntax"
import "core:os"
import "core:sync"

DEFAULT_SOURCE_BUDGET :: 4 << 20

Sources :: struct {
	pool:    ^arenas.Pool,
	budget:  int,
	mutex:   sync.Mutex,
	files:   map[string]Source,
	loaded:  int,
	clock:   int,
	forgets: int,
}

@(private)
Source :: struct {
	file:      ^syntax.File,
	last_used: int,
}

init_sources :: proc(sources: ^Sources, pool: ^arenas.Pool, budget := DEFAULT_SOURCE_BUDGET, allocator := context.allocator) {
	sources.pool = pool
	sources.budget = budget
	sources.files = make(map[string]Source, allocator)
}

destroy_sources :: proc(sources: ^Sources) {
	for _, source in sources.files {
		syntax.release(source.file)
	}
	delete(sources.files)
}

load_source :: proc(sources: ^Sources, path: string) -> ^syntax.File {
	forgets_before_reading: int
	{
		sync.guard(&sources.mutex)
		if source, loaded := touch(sources, path); loaded {
			return syntax.retain(source)
		}
		forgets_before_reading = sources.forgets
	}

	content, error := os.read_entire_file(path, context.temp_allocator)
	if error != nil {
		return nil
	}
	file := syntax.create(sources.pool, path, 0, string(content), uri_from_path(path, context.temp_allocator))

	sync.guard(&sources.mutex)
	if source, loaded := touch(sources, path); loaded {
		syntax.release(file)
		return syntax.retain(source)
	}
	if sources.forgets != forgets_before_reading {
		return file
	}
	sources.clock += 1
	sources.files[file.path] = {file, sources.clock}
	sources.loaded += len(file.text)
	evict_least_used(sources, file)
	return syntax.retain(file)
}

forget_source :: proc(sources: ^Sources, path: string) {
	sync.guard(&sources.mutex)
	sources.forgets += 1
	remove_source(sources, path)
}

is_source_loaded :: proc(sources: ^Sources, path: string) -> bool {
	sync.guard(&sources.mutex)
	return path in sources.files
}

@(private = "file")
touch :: proc(sources: ^Sources, path: string) -> (file: ^syntax.File, loaded: bool) {
	source := (&sources.files[path]) or_return
	sources.clock += 1
	source.last_used = sources.clock
	return source.file, true
}

@(private = "file")
remove_source :: proc(sources: ^Sources, path: string) {
	if source, loaded := sources.files[path]; loaded {
		delete_key(&sources.files, path)
		sources.loaded -= len(source.file.text)
		syntax.release(source.file)
	}
}

@(private = "file")
evict_least_used :: proc(sources: ^Sources, newest: ^syntax.File) {
	for sources.loaded > sources.budget {
		oldest: Source
		for _, source in sources.files {
			if source.file != newest && (oldest.file == nil || source.last_used < oldest.last_used) {
				oldest = source
			}
		}
		if oldest.file == nil {
			return
		}
		remove_source(sources, oldest.file.path)
	}
}
