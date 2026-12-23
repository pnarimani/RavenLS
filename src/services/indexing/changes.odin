package indexing

import "../../cancellation"
import "../../index"
import "../../service"
import "../../syntax"
import "../../threads"
import "../../workspace"
import "core:os"
import "core:strings"

@(private)
Update_Job :: struct {
	indexing: ^Indexing,
	host:     ^service.Host,
	settings: ^workspace.Settings,
	base:     ^index.Snapshot,
	pending:  map[string]^syntax.File,
	paths:    []string,
	update:   index.Update,
}

@(private)
start_update :: proc(indexing: ^Indexing) {
	if indexing.build != nil || indexing.is_updating || len(indexing.pending) == 0 {
		return
	}
	job := new(Update_Job, indexing.host.allocator)
	job.indexing = indexing
	job.host = indexing.host
	job.settings = workspace.retain_settings(indexing.settings)
	job.base = index.retain(indexing.current)
	job.pending = indexing.pending
	indexing.pending = make(map[string]^syntax.File, indexing.host.allocator)
	indexing.is_updating = true
	service.submit(job.host, read_changes, job, release_job)
}

@(private = "file")
release_job :: proc(job: ^Update_Job) {
	allocator := job.host.allocator
	index.release_update(job.update)
	delete(job.update.dropped, allocator)
	for path in job.paths {
		delete(path, allocator)
	}
	delete(job.paths, allocator)
	for path, file in job.pending {
		if file != nil {
			syntax.release(file)
		}
		delete(path, allocator)
	}
	delete(job.pending)
	index.release(job.base)
	workspace.release_settings(job.settings)
	free(job, allocator)
}

@(private = "file")
Change_Reading :: struct {
	job:    ^Update_Job,
	reader: workspace.Bulk_Reader,
	paths:  [dynamic]string,
	drafts: [dynamic]index.Draft,
}

@(private = "file")
read_changes :: proc(job: ^Update_Job, stop: ^cancellation.Token) {
	threads.set_urgency(.Requested)
	reading := Change_Reading {
		job    = job,
		paths  = make([dynamic]string, job.host.allocator),
		drafts = make([dynamic]index.Draft, context.temp_allocator),
	}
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
				add_draft(&reading, file, place_of(job, path) or_else index.Place{directory = directory_of(path), is_in_workspace = true, is_outside = true})
			}
		case strings.has_suffix(path, ".odin"):
			read_again(&reading, path)
		case:
			read_directory_again(&reading, path, stop)
		}
	}
	job.paths = reading.paths[:]
	if cancellation.is_cancelled(stop) {
		release_job(job)
		return
	}
	job.update = index.plan_update(job.host.index_pool, job.base, job.paths, reading.drafts[:], job.host.allocator)
	service.post_to_owner(job.host, publish_update, job, release_job)
}

@(private = "file")
publish_update :: proc(job: ^Update_Job, owner: ^service.Owner) {
	defer release_job(job)
	indexing := job.indexing
	if indexing.current != job.base || indexing.build != nil {
		return
	}
	indexing.is_updating = false
	if len(job.paths) > 0 {
		replace_index(indexing, owner, index.apply_update(job.host.index_pool, indexing.current, job.update))
	}
	start_update(indexing)
}

@(private = "file")
change :: proc(reading: ^Change_Reading, path: string) {
	append(&reading.paths, strings.clone(path, reading.job.host.allocator))
}

@(private = "file")
add_draft :: proc(reading: ^Change_Reading, file: ^syntax.File, place: index.Place) {
	append(&reading.drafts, index.draft_file(file, place, reading.job.settings, context.temp_allocator))
}

@(private = "file")
read_again :: proc(reading: ^Change_Reading, path: string) {
	change(reading, path)
	name := path[len(directory_of(path)):]
	place, is_indexed := place_of(reading.job, path)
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
read_directory_again :: proc(reading: ^Change_Reading, path: string, stop: ^cancellation.Token) {
	job := reading.job
	for known in index.files_under(job.base, path, context.temp_allocator) {
		if known not_in job.pending && !os.exists(known) {
			change(reading, known)
		}
	}
	if !os.is_directory(path) {
		return
	}
	for pkg in workspace.survey_packages(path, stop, context.temp_allocator) {
		for file in pkg.files {
			if file.path not_in job.pending {
				read_again(reading, file.path)
			}
		}
	}
}

@(private = "file")
place_of :: proc(job: ^Update_Job, path: string) -> (place: index.Place, ok: bool) {
	directory := directory_of(path)
	if known, is_known := index.find_package(job.base, directory); is_known && !known.is_outside {
		return {known.directory, known.import_path, known.is_in_workspace, false}, true
	}
	place.directory = directory
	longest := -1
	for collection in job.settings.collections {
		if name, is_inside := path_inside(collection.path, directory); is_inside && len(collection.path) > longest {
			longest = len(collection.path)
			place.import_path = import_path_of(collection.name, name, context.temp_allocator)
		}
	}
	for root in job.settings.roots {
		_, is_inside := path_inside(root, directory)
		place.is_in_workspace ||= is_inside
	}
	return place, place.import_path != "" || place.is_in_workspace
}

@(private = "file")
path_inside :: proc(root, directory: string) -> (inside: string, ok: bool) {
	if !strings.has_prefix(directory, root) {
		return "", false
	}
	rest := directory[len(root):]
	if rest == "" {
		return "", true
	}
	if rest[0] != '/' && rest[0] != '\\' {
		return "", false
	}
	inside, _ = strings.replace_all(rest[1:], `\`, "/", context.temp_allocator)
	for folder in strings.split(inside, "/", context.temp_allocator) {
		if strings.has_prefix(folder, ".") {
			return "", false
		}
	}
	return inside, true
}
