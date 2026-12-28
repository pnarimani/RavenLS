package indexing

import "../../cancellation"
import "../../files"
import "../../index"
import "../../service"
import "../../syntax"
import "../../trace"
import "../../workspace"
import "core:os"
import "core:strings"

@(private = "file")
MAX_PATHS_IN_UPDATE :: 512

@(private)
Update_Job :: struct {
	indexing: ^Indexing,
	host:     ^service.Host,
	settings: ^workspace.Settings,
	base:     ^index.Snapshot,
	pending:  map[string]^syntax.File,
	root:     ^files.Root,
	paths:    []string,
	update:   index.Update,
	next:     ^index.Snapshot,
	left:     [dynamic]string,
	revision: files.Revision,
	is_part:  bool,
}

@(private)
start_update :: proc(indexing: ^Indexing, owner: ^service.Owner) {
	if indexing.build != nil || indexing.is_updating || len(indexing.pending) == 0 {
		return
	}
	job := new(Update_Job, indexing.host.allocator)
	job.indexing = indexing
	job.host = indexing.host
	job.settings = workspace.retain_settings(indexing.settings)
	job.base = index.retain(indexing.current)
	job.is_part = len(indexing.pending) > MAX_PATHS_IN_UPDATE
	job.pending = take_pending(indexing)
	job.left = make([dynamic]string, indexing.host.allocator)
	job.root = files.retain(service.current_view(owner).root)
	job.revision = job.root.revision
	indexing.is_updating = true
	service.submit(job.host, read_changes, job, release_job, .Requested)
}

@(private = "file")
take_pending :: proc(indexing: ^Indexing) -> (taken: map[string]^syntax.File) {
	if len(indexing.pending) <= MAX_PATHS_IN_UPDATE {
		taken = indexing.pending
		indexing.pending = make(map[string]^syntax.File, indexing.host.allocator)
		return
	}
	taken = make(map[string]^syntax.File, indexing.host.allocator)
	paths := make([dynamic]string, 0, MAX_PATHS_IN_UPDATE, context.temp_allocator)
	for path in indexing.pending {
		append(&paths, path)
		if len(paths) == MAX_PATHS_IN_UPDATE {
			break
		}
	}
	for path in paths {
		kept, file := delete_key(&indexing.pending, path)
		taken[kept] = file
	}
	return
}

@(private = "file")
release_job :: proc(job: ^Update_Job) {
	allocator := job.host.allocator
	index.release_update(job.update)
	if job.next != nil {
		index.release(job.next)
	}
	delete(job.update.dropped, allocator)
	for path in job.paths {
		delete(path, allocator)
	}
	delete(job.paths, allocator)
	for path in job.left {
		delete(path, allocator)
	}
	delete(job.left)
	for path, file in job.pending {
		if file != nil {
			syntax.release(file)
		}
		delete(path, allocator)
	}
	delete(job.pending)
	files.release(job.root)
	index.release(job.base)
	workspace.release_settings(job.settings)
	free(job, allocator)
}

@(private = "file")
Change_Reading :: struct {
	job:     ^Update_Job,
	reader:  workspace.Bulk_Reader,
	visited: map[string]bool,
	paths:   [dynamic]string,
	drafts:  [dynamic]index.Draft,
}

@(private = "file")
read_changes :: proc(job: ^Update_Job, stop: ^cancellation.Token) {
	trace.zone("indexing: read changes")
	reading := Change_Reading {
		job     = job,
		visited = make(map[string]bool, context.temp_allocator),
		paths   = make([dynamic]string, job.host.allocator),
		drafts  = make([dynamic]index.Draft, context.temp_allocator),
	}
	directories := make([dynamic]string, context.temp_allocator)
	workspace.init_bulk_reader(&reading.reader, allocator = job.host.allocator)
	defer workspace.destroy_bulk_reader(&reading.reader)
	for path, file in job.pending {
		if cancellation.is_cancelled(stop) {
			break
		}
		switch {
		case file != nil:
			change(&reading, path)
			if os.is_absolute_path(path) {
				add_draft(&reading, file, place_of(job, path, workspace.directory_of(path)) or_else index.Place{directory = workspace.directory_of(path), is_in_workspace = true, is_outside = true})
			}
		case strings.has_suffix(path, ".odin"):
			read_again(&reading, path, workspace.directory_of(path))
		case:
			append(&directories, path)
		}
	}
	read_directories_again(&reading, directories[:], stop)
	job.paths = reading.paths[:]
	if cancellation.is_cancelled(stop) {
		release_job(job)
		return
	}
	if len(job.paths) > 0 {
		job.update = index.plan_update(job.host.index_pool, job.base, job.paths, reading.drafts[:], job.host.allocator)
		job.next = index.apply_update(job.host.index_pool, job.base, job.update)
		if job.next != nil {
			index.prepare(job.next)
		}
	}
	service.post_to_owner(job.host, publish_update, job, release_job)
}

@(private = "file")
publish_update :: proc(job: ^Update_Job, owner: ^service.Owner) {
	trace.zone("indexing: publish update")
	defer release_job(job)
	indexing := job.indexing
	if indexing.current != job.base || indexing.build != nil {
		take_back(indexing, owner, job)
		return
	}
	indexing.is_updating = false
	for path in job.left {
		if path not_in indexing.pending {
			remember(indexing, path, nil)
		}
	}
	next := job.next if job.next != nil else indexing.current
	if !job.is_part && len(job.left) == 0 {
		index.cover(next, job.revision)
	}
	cover_if_idle(indexing, owner, next)
	if job.next != nil {
		replace_index(indexing, owner, index.retain(job.next))
	}
	start_update(indexing, owner)
}

@(private = "file")
take_back :: proc(indexing: ^Indexing, owner: ^service.Owner, job: ^Update_Job) {
	root := service.current_view(owner).root
	for path in job.pending {
		if path not_in indexing.pending && is_carried(indexing, path) {
			remember(indexing, path, files.open_file(root, path))
		}
	}
	for path in job.left {
		if path not_in indexing.pending && is_carried(indexing, path) {
			remember(indexing, path, files.open_file(root, path))
		}
	}
	start_update(indexing, owner)
}

@(private = "file")
change :: proc(reading: ^Change_Reading, path: string) {
	kept := strings.clone(path, reading.job.host.allocator)
	reading.visited[kept] = true
	append(&reading.paths, kept)
}

@(private = "file")
add_draft :: proc(reading: ^Change_Reading, file: ^syntax.File, place: index.Place) {
	append(&reading.drafts, index.draft_file(file, place, reading.job.settings, context.temp_allocator))
}

@(private = "file")
read_again :: proc(reading: ^Change_Reading, path, directory: string) {
	change(reading, path)
	name := path[len(workspace.directory_of(path)):]
	place, is_indexed := place_of(reading.job, path, directory)
	if !is_indexed || strings.has_prefix(strings.trim_left(name, `/\`), ".") {
		return
	}
	Placed :: struct {
		reading: ^Change_Reading,
		place:   index.Place,
	}
	placed := Placed{reading, place}
	workspace.visit_in_bulk(&reading.reader, path, &placed, proc(file: ^syntax.File, placed: ^Placed) {
		add_draft(placed.reading, file, placed.place)
	})
}

@(private = "file")
read_directories_again :: proc(reading: ^Change_Reading, directories: []string, stop: ^cancellation.Token) {
	if len(directories) == 0 {
		return
	}
	Found_File :: struct {
		path, directory: string,
	}
	context.allocator = context.temp_allocator
	found := make([dynamic]Found_File)
	for known in index.files_under(reading.job.base, directories) {
		trace.count(.Stats)
		if !os.exists(known) {
			append(&found, Found_File{path = known})
		}
	}
	places := make([dynamic]string)
	for directory in directories {
		if _, is_indexed := place_of(reading.job, directory, directory); is_indexed {
			append(&places, directory)
		}
		for collection in reading.job.settings.collections {
			if _, is_inside := index.path_inside(directory, collection.path); is_inside && collection.path != directory {
				append(&places, collection.path)
			}
		}
	}
	for directory in places {
		trace.count(.Stats)
		if !os.is_directory(directory) {
			continue
		}
		for pkg in workspace.survey_packages(directory, stop, excluded = index.excluded_below(reading.job.settings, directory)) {
			for file in pkg.files {
				append(&found, Found_File{file.path, pkg.directory})
			}
		}
	}
	for file in found {
		if is_up_to_date(reading, file.path) {
			continue
		}
		if len(reading.paths) >= MAX_PATHS_IN_UPDATE {
			append(&reading.job.left, strings.clone(file.path, reading.job.host.allocator))
			continue
		}
		if file.directory == "" {
			change(reading, file.path)
		} else {
			read_again(reading, file.path, file.directory)
		}
	}
}

@(private = "file")
is_up_to_date :: proc(reading: ^Change_Reading, path: string) -> bool {
	return path in reading.visited || files.open_file(reading.job.root, path) != nil
}

@(private = "file")
place_of :: proc(job: ^Update_Job, path, directory: string) -> (place: index.Place, ok: bool) {
	if known, is_known := index.place_of_file(job.base, path); is_known && !known.is_outside {
		return known, true
	}
	if known, is_known := index.find_package(job.base, directory); is_known && !known.is_outside {
		return {known.directory, known.import_path, known.is_in_workspace, false, known.link}, true
	}
	place.directory = directory
	longest := -1
	for collection in job.settings.collections {
		if name, is_inside := index.path_inside(collection.path, directory); is_inside && len(collection.path) > longest && !workspace.is_excluded(index.excluded_below(job.settings, collection.path), collection.path, directory) {
			longest = len(collection.path)
			place.import_path = index.import_path_in(collection.name, name, context.temp_allocator)
		}
	}
	for root in job.settings.roots {
		_, is_inside := index.path_inside(root, directory)
		place.is_in_workspace ||= is_inside && !workspace.is_excluded(job.settings.excluded, root, directory)
	}
	return place, place.import_path != "" || place.is_in_workspace
}
