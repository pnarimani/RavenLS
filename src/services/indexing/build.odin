package indexing

import "../../cancellation"
import "../../index"
import "../../machine"
import "../../service"
import "../../workspace"
import "core:mem/virtual"
import "core:sync"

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
	build:       ^Build,
	using found: index.Source_Chunk,
	segment:     ^index.Segment,
}

@(private)
start_build :: proc(indexing: ^Indexing, settings: ^workspace.Settings) -> ^Build {
	build := new(Build, indexing.host.allocator)
	build.indexing = indexing
	build.host = indexing.host
	build.settings = workspace.retain_settings(settings)
	build.reference_count = 2
	workspace.init_bulk_reader(&build.reader, machine.limits_now(build.host.machine).reading, allocator = indexing.host.allocator)
	service.submit(build.host, divide_work, build, release_build, .Requested)
	return build
}

@(private)
cancel_build :: proc(build: ^Build) {
	cancellation.cancel(&build.token)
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
	allocator := virtual.arena_allocator(&build.arena)
	sources := index.find_sources(build.settings, build.settings.collections, stop, allocator)
	if is_stopped(build, stop) {
		return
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
discard_chunk :: proc(chunk: ^Chunk) {
	release_build(chunk.build)
}

@(private = "file")
read_chunk :: proc(chunk: ^Chunk, stop: ^cancellation.Token) {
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
		if platform, is_platform := platform_of(indexing, build); is_platform {
			finish_platform(indexing, owner, platform, create_snapshot(build, build.chunks, true))
		}
		return
	}
	replace_index(indexing, owner, create_snapshot(build, build.chunks, true))
	indexing.build = nil
	release_build(build)
	start_platform_builds(indexing, owner)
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

