package check

import "../coroutines"
import "../index"
import "../lsp"
import "../sema"
import "../snapshot"
import "../syntax"
import "../workspace"
import "core:os"
import "core:slice"
import "core:sync"

@(private = "file")
Chunk :: struct {
	job:     ^Job,
	sources: []index.Source,
	segment: ^index.Segment,
}

@(private = "file")
Search :: struct {
	job:       ^Job,
	directory: string,
}

@(private)
build_index :: proc(job: ^Job) -> ^index.Snapshot {
	collections := make([dynamic]workspace.Collection, context.temp_allocator)
	for collection in job.settings.collections {
		if !workspace.is_built_in_collection(collection.name) {
			append(&collections, collection)
		}
	}
	sources := slice.to_dynamic(index.find_sources(job.settings, collections[:], allocator = job.allocator), job.allocator)
	known := make(map[string]bool, context.temp_allocator)
	for source in sources {
		known[source.place.directory] = true
	}
	for pkg in job.packages {
		if pkg.directory in known {
			continue
		}
		for file in pkg.files {
			append(&sources, index.Source{{directory = pkg.directory, is_in_workspace = true, is_outside = true}, file.path, file.size})
		}
	}

	divided, _ := index.divide_sources(sources[:], job.allocator)
	chunks := make([]Chunk, len(divided), job.allocator)
	sync.wait_group_add(&job.running, len(chunks))
	for &chunk, i in chunks {
		chunk = {job, divided[i].sources, nil}
		start_task(job, read_chunk, &chunk)
	}
	sync.wait_group_wait(&job.running)
	segments := make([]^index.Segment, len(chunks), context.temp_allocator)
	for chunk, i in chunks {
		segments[i] = chunk.segment
	}
	built := index.create(&job.indexes, segments)
	for segment in segments {
		index.release_segment(segment)
	}
	return built
}

@(private = "file")
read_chunk :: proc(data: rawptr) {
	chunk := (^Chunk)(data)
	job := chunk.job
	defer sync.wait_group_done(&job.running)
	chunk.segment = index.read_sources(&job.indexes, &job.reader, job.settings, chunk.sources)
}

@(private)
find_mistakes :: proc(job: ^Job) {
	job.reach = coroutines.reach_of(job.indexed_view.index, job.allocator)
	searches := make([dynamic]Search, job.allocator)
	for pkg in job.packages {
		if coroutines.can_reach(job.reach, pkg.directory) && !coroutines.is_library(job.reach, pkg.directory) {
			append(&searches, Search{job, pkg.directory})
		}
	}
	sync.wait_group_add(&job.running, len(searches))
	for &search in searches {
		start_task(job, search_package, &search)
	}
	sync.wait_group_wait(&job.running)
}

@(private = "file")
search_package :: proc(data: rawptr) {
	search := (^Search)(data)
	job := search.job
	defer sync.wait_group_done(&job.running)
	context.allocator = context.temp_allocator
	view := job.indexed_view
	files := snapshot.begin_files(view)
	defer snapshot.end_files(&files)
	session := new(sema.Session)
	session^ = sema.begin(&files, &job.semantics, &job.stop)
	defer sema.end(session)
	projects := index.programs_importing(view.index, search.directory)
	names := make([dynamic]string)
	append(&names, workspace.project_name_of(search.directory))
	for directory in projects {
		append(&names, workspace.project_name_of(directory))
	}
	for path in snapshot.package_files(view, search.directory) {
		if !is_selected(job.selection, path) {
			continue
		}
		file := snapshot.hold_file(&files, path)
		if file == nil || !workspace.belongs_to_target(os.base(path), syntax.tree(file).tags[:], job.settings.target, names[:]) {
			continue
		}
		for finding in coroutines.find(session, file, job.reach) {
			related := make([dynamic]Found_Place)
			for cause in finding.causes {
				if holder := snapshot.hold_file(&files, cause.path); holder != nil {
					append(&related, Found_Place{location_in(holder, cause.start), cause.message})
				}
			}
			severity := lsp.Diagnostic_Severity.Hint if finding.is_hint else .Warning
			add_finding(job, &job.found, {location_in(file, finding.start), location_in(file, finding.end), severity, finding.message, related[:]})
		}
	}
}
