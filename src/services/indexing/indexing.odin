package indexing

import "../../arenas"
import "../../cancellation"
import "../../index"
import "../../service"
import "../../workspace"

SERVICE := service.Service {
	name             = "indexing",
	start            = start,
	settings_changed = settings_changed,
	stop             = stop,
}

@(private)
Indexing :: struct {
	host:       ^service.Host,
	pool:       arenas.Pool,
	generation: int,
}

@(private)
Job :: struct {
	indexing:   ^Indexing,
	generation: int,
	settings:   ^workspace.Settings,
	result:     ^index.Snapshot,
}

@(private)
start :: proc(host: ^service.Host) -> rawptr {
	indexing := new(Indexing, host.allocator)
	indexing.host = host
	arenas.init(&indexing.pool, index.ARENA_LIMITS, host.allocator)
	return indexing
}

@(private)
stop :: proc(data: rawptr) {
	indexing := (^Indexing)(data)
	arenas.destroy(&indexing.pool)
	free(indexing, indexing.host.allocator)
}

@(private)
settings_changed :: proc(data: rawptr, owner: ^service.Owner, settings: ^workspace.Settings) {
	indexing := (^Indexing)(data)
	indexing.generation += 1
	job := new(Job, indexing.host.allocator)
	job.indexing = indexing
	job.generation = indexing.generation
	job.settings = workspace.retain_settings(settings)
	service.submit(indexing.host, list_packages, job, discard)
}

@(private)
list_packages :: proc(job: ^Job, stop: ^cancellation.Token) {
	packages := make([dynamic]index.Package, context.temp_allocator)
	for collection in job.settings.collections {
		add_packages(&packages, collection.name, collection.path, stop)
	}
	for root in job.settings.roots {
		add_packages(&packages, "", root, stop)
	}
	if cancellation.is_cancelled(stop) {
		discard(job)
		return
	}
	job.result = index.create(&job.indexing.pool, packages[:])
	service.post_to_owner(job.indexing.host, publish, job, discard)
}

@(private)
add_packages :: proc(packages: ^[dynamic]index.Package, collection, root: string, stop: ^cancellation.Token) {
	for found in workspace.list_packages(root, stop, context.temp_allocator) {
		append(packages, index.Package{collection, found.name, found.directory})
	}
}

@(private)
publish :: proc(job: ^Job, owner: ^service.Owner) {
	if job.generation == job.indexing.generation {
		service.publish_index(owner, index.retain(job.result))
	}
	discard(job)
}

@(private)
discard :: proc(job: ^Job) {
	if job.result != nil {
		index.release(job.result)
	}
	workspace.release_settings(job.settings)
	free(job, job.indexing.host.allocator)
}
