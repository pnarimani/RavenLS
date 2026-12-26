package check

import "../cancellation"
import "../compiler"
import "../coroutines"
import "../index"
import "../lsp"
import "../pointer_parameters"
import "../request"
import "../usages"
import "../sema"
import "../snapshot"
import "../syntax"
import "../workspace"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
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
	is_named:  bool,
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
	add_packages :: proc(sources: ^[dynamic]index.Source, known: ^map[string]bool, packages: []workspace.Surveyed_Package, is_checked: bool) {
		for pkg in packages {
			if pkg.directory in known {
				continue
			}
			known[pkg.directory] = true
			for file in pkg.files {
				append(sources, index.Source{{directory = pkg.directory, is_in_workspace = is_checked, is_outside = true}, file.path, file.size})
			}
		}
	}
	add_packages(&sources, &known, job.packages, true)
	add_packages(&sources, &known, workspace.survey_excluded_packages(job.settings, allocator = job.allocator), false)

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
		add_search(job, &searches, pkg.directory, true)
	}
	imported := make([]index.Importers, len(job.packages), context.temp_allocator)
	for pkg, i in job.packages {
		imported[i] = index.importers_of(job.indexed_view.index, pkg.directory, context.temp_allocator)
	}
	for pkg in job.surroundings {
		for importers in imported {
			if index.is_importer(importers, pkg.directory) {
				add_search(job, &searches, pkg.directory, false)
				break
			}
		}
	}
	sync.wait_group_add(&job.running, len(searches))
	for &search in searches {
		start_task(job, search_package, &search)
	}
	sync.wait_group_wait(&job.running)
	if job.unsearched > 0 {
		add_note(job, &job.notes, fmt.tprintf("%d other %s too complex to find every mistake with coroutines in %s.", job.unsearched, "file is" if job.unsearched == 1 else "files are", "it" if job.unsearched == 1 else "them"))
	}
}

@(private = "file")
add_search :: proc(job: ^Job, searches: ^[dynamic]Search, directory: string, is_named: bool) {
	may_pause := job.settings.warns_about_coroutines && coroutines.can_reach(job.reach, directory) && !coroutines.is_library(job.reach, directory)
	if may_pause || is_named && job.settings.warns_readonly_pointers {
		append(searches, Search{job, directory, is_named})
	}
}

@(private = "file")
search_package :: proc(data: rawptr) {
	search := (^Search)(data)
	job := search.job
	defer sync.wait_group_done(&job.running)
	if cancellation.is_cancelled(&job.interruption.stop) {
		return
	}
	context.allocator = context.temp_allocator
	shared := job.indexed_view
	paths := snapshot.package_files(shared, search.directory)
	if !holds_programs(job, search.directory, paths) {
		search_files(job, shared, search.directory, paths)
		return
	}
	for path, i in paths {
		if search.is_named && path not_in job.selected {
			continue
		}
		listings := workspace.create_listings(&job.listings, job.settings.target, nil, {search.directory, path})
		defer workspace.release_listings(listings)
		view := snapshot.create({settings = job.settings, listings = listings, sources = &job.sources, index = shared.index})
		defer snapshot.release(view)
		search_files(job, view, search.directory, paths[i:i + 1])
	}
}

@(private = "file")
holds_programs :: proc(job: ^Job, directory: string, paths: []string) -> bool {
	project := workspace.project_name_of(directory)
	seen: compiler.Programs
	for path in paths {
		if file := workspace.load_source(&job.sources, path); file != nil {
			compiler.count_program(&seen, compiler.read_header(file.text, job.settings.target, project = project))
			syntax.release(file)
		}
	}
	return compiler.holds_programs(seen)
}

@(private = "file")
search_files :: proc(job: ^Job, view: ^snapshot.View, directory: string, paths: []string) {
	projects := index.programs_importing(view.index, directory)
	names := make([dynamic]string)
	append(&names, workspace.project_name_of(directory))
	for importer in projects {
		append(&names, workspace.project_name_of(importer))
	}
	files := snapshot.begin_files(view)
	defer snapshot.end_files(&files)
	knowledge: coroutines.Knowledge
	for path in paths {
		file := snapshot.hold_file(&files, path)
		if file != nil && workspace.belongs_to_target(os.base(path), syntax.tree(file).tags[:], job.settings.target, names[:]) {
			search_file(job, &files, file, &knowledge)
		}
	}
}

@(private = "file")
search_file :: proc(job: ^Job, files: ^snapshot.Request_Files, file: ^syntax.File, knowledge: ^coroutines.Knowledge) {
	if job.settings.warns_about_coroutines {
		search_coroutines(job, files, file, knowledge)
	}
	if job.settings.warns_readonly_pointers && file.path in job.selected {
		search_pointers(job, files.view, file.path)
	}
}

@(private = "file")
search_pointers :: proc(job: ^Job, view: ^snapshot.View, path: string) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	client: lsp.Client
	providers: request.Providers
	shared: request.Shared
	ctx: request.Context
	request.begin(&ctx, &shared, &client, snapshot.retain(view), &job.semantics, &providers)
	defer request.end(&ctx)
	file := request.file_at(&ctx, path)
	if file == nil {
		return
	}
	search: usages.Search
	usages.begin(&search, &ctx)
	defer usages.end(&search)
	for finding in pointer_parameters.find(&search, file, stop = &job.interruption.stop) {
		add_finding(job, &job.found, {location_in(file, finding.start), location_in(file, finding.end), .Warning, finding.message, nil})
	}
}

@(private = "file")
search_coroutines :: proc(job: ^Job, files: ^snapshot.Request_Files, file: ^syntax.File, knowledge: ^coroutines.Knowledge) {
	session := new(sema.Session)
	session^ = sema.begin(files, &job.semantics, &job.interruption.stop)
	defer sema.end(session)
	for finding in coroutines.find(session, file, job.reach, knowledge = knowledge) {
		related := make([dynamic]Found_Place)
		is_shown := file.path in job.selected
		for cause in finding.causes {
			is_shown ||= cause.path in job.selected
			if holder := snapshot.hold_file(files, cause.path); holder != nil {
				append(&related, Found_Place{location_in(holder, cause.start), cause.message})
			}
		}
		if !is_shown {
			add_hidden(job, file.path, finding.start, finding.message)
			continue
		}
		severity := lsp.Diagnostic_Severity.Hint if finding.is_hint else .Warning
		add_finding(job, &job.found, {location_in(file, finding.start), location_in(file, finding.end), severity, finding.message, related[:]})
	}
	if sema.is_cut_off(session) {
		knowledge^ = {}
		if file.path in job.selected {
			add_note(job, &job.notes, strings.concatenate({shown_path(job, file.path), " is too complex to find every mistake with coroutines in it."}))
		} else {
			sync.atomic_add(&job.unsearched, 1)
		}
	}
}
