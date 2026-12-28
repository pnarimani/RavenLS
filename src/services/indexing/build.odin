package indexing

import "base:runtime"
import "../../cancellation"
import "../../index"
import "../../machine"
import "../../service"
import "../../trace"
import "../../workspace"
import "core:mem/virtual"
import "core:slice"
import "core:strings"
import "core:sync"

@(private)
Build :: struct {
	indexing:         ^Indexing,
	host:             ^service.Host,
	settings:         ^workspace.Settings,
	carried:          ^index.Snapshot,
	kept:             map[string]bool,
	token:            cancellation.Token,
	reader:           workspace.Bulk_Reader,
	arena:            virtual.Arena,
	chunks:           []Chunk,
	workspace_chunks: int,
	workspace_left:   int,
	left:             int,
	reference_count:  int,
	loaded:           [dynamic]^index.Segment,
	to_store:         []Stored_Group,
}

@(private = "file")
Stored_Group :: struct {
	group:       string,
	description: []byte,
}

@(private = "file")
Store :: struct {
	host:        ^service.Host,
	group:       string,
	description: []byte,
	segments:    []^index.Segment,
}

@(private)
Chunk :: struct {
	build:       ^Build,
	using found: index.Source_Chunk,
	segment:     ^index.Segment,
}

@(private)
start_build :: proc(indexing: ^Indexing) -> ^Build {
	trace.zone("indexing: start build")
	build := new(Build, indexing.host.allocator)
	build.indexing = indexing
	build.host = indexing.host
	build.settings = workspace.retain_settings(indexing.settings)
	build.reference_count = 2
	if indexing.current != nil && indexing.built != nil {
		build.kept = index.kept_groups(indexing.built, build.settings, virtual.arena_allocator(&build.arena))
		if len(build.kept) > 0 {
			build.carried = index.retain(indexing.current)
		}
	}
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
	for segment in build.loaded {
		index.release_segment(segment)
	}
	delete(build.loaded)
	workspace.destroy_bulk_reader(&build.reader)
	workspace.release_settings(build.settings)
	if build.carried != nil {
		index.release(build.carried)
	}
	virtual.arena_destroy(&build.arena)
	free(build, build.host.allocator)
}

@(private = "file")
is_stopped :: proc(build: ^Build, stop: ^cancellation.Token) -> bool {
	return cancellation.is_cancelled(stop) || cancellation.is_cancelled(&build.token)
}

@(private = "file")
divide_work :: proc(build: ^Build, stop: ^cancellation.Token) {
	trace.zone("indexing: divide work")
	defer release_build(build)
	allocator := virtual.arena_allocator(&build.arena)
	collections := make([dynamic]workspace.Collection, context.temp_allocator)
	for collection in build.settings.collections {
		if index.group_of(build.settings, collection.path, false) not_in build.kept {
			append(&collections, collection)
		}
	}
	sources := index.find_sources(build.settings, collections[:], stop, allocator)
	if is_stopped(build, stop) {
		return
	}
	if build.host.cache_directory != "" {
		sources = load_cached(build, sources, allocator)
	}
	found, workspace_chunks := index.divide_sources(sources, context.temp_allocator)
	build.workspace_chunks = workspace_chunks
	build.chunks = make([]Chunk, len(found), allocator)
	for &chunk, k in build.chunks {
		chunk = {build, found[k], nil}
	}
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
load_cached :: proc(build: ^Build, sources: []index.Source, allocator: runtime.Allocator) -> []index.Source {
	build.loaded = make([dynamic]^index.Segment, build.host.allocator)
	left := make([dynamic]index.Source, 0, len(sources), allocator)
	to_store := make([dynamic]Stored_Group, allocator)
	for first := 0; first < len(sources); {
		group := sources[first].group
		past := first + 1
		for past < len(sources) && sources[past].group == group {
			past += 1
		}
		grouped := sources[first:past]
		first = past
		if group == "" {
			append(&left, ..grouped)
			continue
		}
		description := index.describe_group(build.settings, group, grouped, allocator)
		if segments, is_cached := index.load_group(build.host.index_pool, build.host.cache_directory, group, description, context.temp_allocator); is_cached {
			append(&build.loaded, ..segments)
			continue
		}
		append(&left, ..grouped)
		append(&to_store, Stored_Group{group, description})
	}
	build.to_store = to_store[:]
	return left[:]
}

@(private = "file")
store_read_groups :: proc(build: ^Build) {
	for stored in build.to_store {
		allocator := build.host.allocator
		store := new(Store, allocator)
		store.host = build.host
		store.group = strings.clone(stored.group, allocator)
		store.description = slice.clone(stored.description, allocator)
		segments := make([dynamic]^index.Segment, allocator)
		for chunk in build.chunks {
			if chunk.segment != nil && chunk.sources[0].group == stored.group {
				index.retain_segment(chunk.segment)
				append(&segments, chunk.segment)
			}
		}
		store.segments = segments[:]
		service.submit(build.host, store_group, store, discard_store)
	}
}

@(private = "file")
store_group :: proc(store: ^Store, stop: ^cancellation.Token) {
	index.store_group(store.host.cache_directory, store.group, store.description, store.segments)
	discard_store(store)
}

@(private = "file")
discard_store :: proc(store: ^Store) {
	allocator := store.host.allocator
	for segment in store.segments {
		index.release_segment(segment)
	}
	delete(store.segments, allocator)
	delete(store.group, allocator)
	delete(store.description, allocator)
	free(store, allocator)
}

@(private = "file")
discard_chunk :: proc(chunk: ^Chunk) {
	release_build(chunk.build)
}

@(private = "file")
read_chunk :: proc(chunk: ^Chunk, stop: ^cancellation.Token) {
	trace.zone("indexing: read chunk")
	build := chunk.build
	defer release_build(build)
	chunk.segment = index.read_sources(build.host.index_pool, &build.reader, build.settings, chunk.sources, stop, &build.token)
	if chunk.segment == nil {
		return
	}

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
	trace.zone("indexing: publish workspace")
	defer release_build(build)
	indexing := build.indexing
	if indexing.build == build && indexing.current == nil {
		replace_index(indexing, owner, create_snapshot(build, build.chunks[:build.workspace_chunks]))
	}
}

@(private = "file")
publish_everything :: proc(build: ^Build, owner: ^service.Owner) {
	trace.zone("indexing: publish everything")
	defer release_build(build)
	indexing := build.indexing
	if indexing.build != build {
		return
	}
	indexing.build = nil
	store_read_groups(build)
	if indexing.built != nil {
		workspace.release_settings(indexing.built)
	}
	indexing.built = workspace.retain_settings(build.settings)
	forget_kept(indexing)
	indexing.kept = make(map[string]bool, build.host.allocator)
	for group in build.kept {
		indexing.kept[strings.clone(group, build.host.allocator)] = true
	}
	next := create_snapshot(build, build.chunks)
	cover_if_idle(indexing, owner, next)
	replace_index(indexing, owner, next)
	release_build(build)
	start_update(indexing, owner)
}

@(private = "file")
create_snapshot :: proc(build: ^Build, chunks: []Chunk) -> ^index.Snapshot {
	segments := make([dynamic]^index.Segment, 0, len(chunks) + len(build.loaded), context.temp_allocator)
	for chunk in chunks {
		append(&segments, chunk.segment)
	}
	if len(chunks) == len(build.chunks) {
		append(&segments, ..build.loaded[:])
	}
	if build.carried != nil {
		return index.create_carrying(build.host.index_pool, build.carried, build.settings, build.kept, segments[:], 0)
	}
	return index.create(build.host.index_pool, segments[:], 0)
}

