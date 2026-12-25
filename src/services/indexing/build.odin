package indexing

import "../../cancellation"
import "../../index"
import "../../machine"
import "../../service"
import "../../syntax"
import "../../workspace"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"

@(private = "file")
CHUNK_BYTES :: 1 << 20
@(private = "file")
MAX_FILES_IN_CHUNK :: 128

@(private)
Build :: struct {
	indexing:         ^Indexing,
	host:             ^service.Host,
	settings:         ^workspace.Settings,
	token:            cancellation.Token,
	reader:           workspace.Bulk_Reader,
	arena:            virtual.Arena,
	chunks:           []Chunk,
	workspace_chunks: int,
	workspace_left:   int,
	left:             int,
	reference_count:  int,
}

@(private)
Chunk :: struct {
	build:   ^Build,
	sources: []Source,
	size:    int,
	segment: ^index.Segment,
}

@(private)
Source :: struct {
	place: index.Place,
	path:  string,
	size:  int,
}

@(private)
start_build :: proc(indexing: ^Indexing) -> ^Build {
	build := new(Build, indexing.host.allocator)
	build.indexing = indexing
	build.host = indexing.host
	build.settings = workspace.retain_settings(indexing.settings)
	build.reference_count = 2
	workspace.init_bulk_reader(&build.reader, machine.limits_now(build.host.machine).reading, allocator = indexing.host.allocator)
	service.submit(build.host, divide_work, build, release_build, .Requested)
	return build
}

@(private)
release_build :: proc(build: ^Build) {
	if sync.atomic_sub(&build.reference_count, 1) != 1 {
		return
	}
	for chunk in build.chunks {
		if chunk.segment != nil {
			index.release_segment(chunk.segment)
		}
	}
	workspace.destroy_bulk_reader(&build.reader)
	workspace.release_settings(build.settings)
	virtual.arena_destroy(&build.arena)
	free(build, build.host.allocator)
}

@(private = "file")
is_stopped :: proc(build: ^Build, stop: ^cancellation.Token) -> bool {
	return cancellation.is_cancelled(stop) || cancellation.is_cancelled(&build.token)
}

@(private = "file")
divide_work :: proc(build: ^Build, stop: ^cancellation.Token) {
	defer release_build(build)
	sources := find_sources(build, stop)
	if is_stopped(build, stop) {
		return
	}
	divide(build, sources)
	build.left = len(build.chunks)
	build.workspace_left = build.workspace_chunks
	if len(build.chunks) == 0 {
		post(build, publish_everything)
		return
	}
	sync.atomic_add(&build.reference_count, len(build.chunks))
	for &chunk in build.chunks {
		service.submit(build.host, read_chunk, &chunk, discard_chunk, .Requested)
	}
}

@(private = "file")
find_sources :: proc(build: ^Build, stop: ^cancellation.Token) -> []Source {
	allocator := virtual.arena_allocator(&build.arena)
	places := make(map[string]index.Place, context.temp_allocator)
	surveyed := make([dynamic]workspace.Surveyed_Package, context.temp_allocator)
	collections := slice.clone(build.settings.collections, context.temp_allocator)
	slice.stable_sort_by(collections, proc(a, b: workspace.Collection) -> bool {
		return len(a.path) > len(b.path)
	})
	for collection in collections {
		for pkg in workspace.survey_packages(collection.path, stop, allocator, excluded_below(build.settings, collection.path)) {
			if pkg.directory not_in places {
				places[pkg.directory] = {pkg.directory, import_path_of(collection.name, pkg.name, allocator), false, false, ""}
				append(&surveyed, pkg)
			}
		}
	}
	for root in build.settings.roots {
		for pkg in workspace.survey_packages(root, stop, allocator, build.settings.excluded) {
			if pkg.directory in places {
				place := &places[pkg.directory]
				place.is_in_workspace = true
			} else {
				places[pkg.directory] = {pkg.directory, "", true, false, link_to(build.settings, root, pkg, allocator)}
				append(&surveyed, pkg)
			}
		}
	}

	sources := make([dynamic]Source, allocator)
	has_owner := make(map[string]bool, context.temp_allocator)
	for pkg in surveyed {
		for file in pkg.files {
			directory := directory_of(file.path)
			is_linked := directory != pkg.directory
			if !is_linked || directory not_in places && file.path not_in has_owner {
				if is_linked {
					has_owner[file.path] = true
				}
				append(&sources, Source{places[pkg.directory], file.path, file.size})
			}
		}
	}
	slice.stable_sort_by(sources[:], proc(a, b: Source) -> bool {
		return a.place.is_in_workspace && !b.place.is_in_workspace
	})
	return sources[:]
}

@(private = "file")
link_to :: proc(settings: ^workspace.Settings, root: string, pkg: workspace.Surveyed_Package, allocator := context.allocator) -> string {
	for other in settings.roots {
		if workspace.is_inside(pkg.directory, other) {
			return ""
		}
	}
	joined, _ := os.join_path({root, pkg.name}, allocator)
	return joined
}

@(private = "file")
divide :: proc(build: ^Build, sources: []Source) {
	chunks := make([dynamic]Chunk, virtual.arena_allocator(&build.arena))
	first, size := 0, 0
	for source, i in sources {
		size += source.size
		is_last := i == len(sources) - 1
		is_last_of_package := is_last || sources[i + 1].place.directory != source.place.directory
		is_last_of_workspace := source.place.is_in_workspace && (is_last || !sources[i + 1].place.is_in_workspace)
		is_full := size >= CHUNK_BYTES || i - first + 1 >= MAX_FILES_IN_CHUNK
		if is_full && is_last_of_package || is_last || is_last_of_workspace {
			append(&chunks, Chunk{build = build, sources = sources[first:i + 1], size = size})
			build.workspace_chunks += 1 if source.place.is_in_workspace else 0
			first, size = i + 1, 0
		}
	}
	build.chunks = chunks[:]
	slice.stable_sort_by(build.chunks[build.workspace_chunks:], proc(a, b: Chunk) -> bool {
		return a.size > b.size
	})
}

@(private = "file")
discard_chunk :: proc(chunk: ^Chunk) {
	release_build(chunk.build)
}

@(private = "file")
Reading :: struct {
	build:  ^Build,
	source: Source,
	drafts: ^[dynamic]index.Draft,
}

@(private = "file")
read_chunk :: proc(chunk: ^Chunk, stop: ^cancellation.Token) {
	build := chunk.build
	defer release_build(build)
	drafts := make([dynamic]index.Draft, 0, len(chunk.sources), context.temp_allocator)
	for source in chunk.sources {
		if is_stopped(build, stop) {
			return
		}
		if !source.place.is_in_workspace && !is_for_target(source.path, build.settings.target) {
			append(&drafts, index.draft_unread(source.path, source.place))
			continue
		}
		reading := Reading{build, source, &drafts}
		memory := workspace.TREE_BYTES_PER_CODE_BYTE if source.place.is_in_workspace else workspace.OUTLINE_BYTES_PER_CODE_BYTE
		workspace.visit_in_bulk(&build.reader, source.path, &reading, proc(file: ^syntax.File, reading: ^Reading) {
			if !reading.source.place.is_in_workspace {
				_ = syntax.outline(file)
			}
			append(reading.drafts, index.draft_file(file, reading.source.place, reading.build.settings, context.temp_allocator))
		}, memory)
	}
	chunk.segment = index.create_segment(build.host.index_pool, drafts[:])

	is_in_workspace := chunk.sources[0].place.is_in_workspace
	is_workspace_read := is_in_workspace && sync.atomic_sub(&build.workspace_left, 1) == 1
	is_everything_read := sync.atomic_sub(&build.left, 1) == 1
	if is_everything_read {
		post(build, publish_everything)
	} else if is_workspace_read {
		post(build, publish_workspace)
	}
}

@(private = "file")
post :: proc(build: ^Build, run: proc(build: ^Build, owner: ^service.Owner)) {
	sync.atomic_add(&build.reference_count, 1)
	service.post_to_owner(build.host, run, build, release_build)
}

@(private = "file")
publish_workspace :: proc(build: ^Build, owner: ^service.Owner) {
	defer release_build(build)
	indexing := build.indexing
	if indexing.build == build && indexing.current == nil {
		replace_index(indexing, owner, create_snapshot(build, build.chunks[:build.workspace_chunks], false))
	}
}

@(private = "file")
publish_everything :: proc(build: ^Build, owner: ^service.Owner) {
	defer release_build(build)
	indexing := build.indexing
	if indexing.build != build {
		return
	}
	replace_index(indexing, owner, create_snapshot(build, build.chunks, true))
	indexing.build = nil
	release_build(build)
	start_update(indexing, owner)
}

@(private = "file")
create_snapshot :: proc(build: ^Build, chunks: []Chunk, is_complete: bool) -> ^index.Snapshot {
	segments := make([]^index.Segment, len(chunks), context.temp_allocator)
	for chunk, i in chunks {
		segments[i] = chunk.segment
	}
	return index.create(build.host.index_pool, segments, is_complete)
}

@(private)
import_path_of :: proc(collection, name: string, allocator := context.allocator) -> string {
	return strings.concatenate({collection, ":", name if name != "" else "."}, allocator)
}

@(private)
directory_of :: proc(path: string) -> string {
	return path[:max(0, strings.last_index_any(path, `/\`))]
}

@(private = "file")
is_for_target :: proc(path: string, target: workspace.Target) -> bool {
	return workspace.is_package_file(path[len(directory_of(path)) + 1:], target)
}
