package indexing

import "../../cancellation"
import "../../files"
import "../../index"
import "../../service"
import "../../syntax"
import "../../trace"
import "../../workspace"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"

@(private = "file")
MAX_PATHS_IN_UPDATE :: 512
@(private = "file")
FILES_IN_PART :: 32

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
	arena:    virtual.Arena,
	parts:    []Part,
	segments: []^index.Segment,
	unread:   int,
}

@(private = "file")
Target :: struct {
	path:  string,
	place: index.Place,
	open:  ^syntax.File,
}

@(private = "file")
Part :: struct {
	job:     ^Update_Job,
	targets: []Target,
	number:  int,
	is_read: bool,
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
	paths := make([dynamic]string, 0, len(indexing.pending), context.temp_allocator)
	for path in indexing.pending {
		append(&paths, path)
	}
	slice.sort_by(paths[:], is_before)
	past := MAX_PATHS_IN_UPDATE
	for past < len(paths) && workspace.directory_of(paths[past]) == workspace.directory_of(paths[past - 1]) {
		past += 1
	}
	for path in paths[:past] {
		kept, file := delete_key(&indexing.pending, path)
		taken[kept] = file
	}
	return
}

@(private = "file")
is_before :: proc(a, b: string) -> bool {
	first, second := workspace.directory_of(a), workspace.directory_of(b)
	return first < second || first == second && a < b
}

@(private = "file")
release_job :: proc(job: ^Update_Job) {
	allocator := job.host.allocator
	index.release_update(job.update)
	delete(job.update.added, allocator)
	for segment in job.segments {
		if segment != nil {
			index.release_segment(segment)
		}
	}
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
	if job.base != nil {
		index.release(job.base)
	}
	workspace.release_settings(job.settings)
	virtual.arena_destroy(&job.arena)
	free(job, allocator)
}

@(private = "file")
Change_Reading :: struct {
	job:     ^Update_Job,
	visited: map[string]bool,
	paths:   [dynamic]string,
	targets: [dynamic]Target,
}

@(private = "file")
read_changes :: proc(job: ^Update_Job, stop: ^cancellation.Token) {
	trace.zone("indexing: read changes")
	reading := Change_Reading {
		job     = job,
		visited = make(map[string]bool, context.temp_allocator),
		paths   = make([dynamic]string, job.host.allocator),
		targets = make([dynamic]Target, virtual.arena_allocator(&job.arena)),
	}
	directories := make([dynamic]string, context.temp_allocator)
	for path, file in job.pending {
		if cancellation.is_cancelled(stop) {
			break
		}
		switch {
		case file != nil:
			change(&reading, path)
			if os.is_absolute_path(path) {
				add_target(&reading, place_of(job, path, workspace.directory_of(path)) or_else index.Place{directory = workspace.directory_of(path), is_in_workspace = true, is_outside = true}, file)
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
	if len(reading.targets) > FILES_IN_PART {
		read_in_parts(job, reading.targets[:])
		return
	}
	drafts := make([dynamic]index.Draft, 0, len(reading.targets), context.temp_allocator)
	read_targets(job, reading.targets[:], &drafts)
	if len(job.paths) > 0 {
		job.update = index.plan_update(job.host.index_pool, job.base, job.paths, drafts[:], job.host.allocator)
	}
	finish_update(job)
}

@(private = "file")
read_in_parts :: proc(job: ^Update_Job, targets: []Target) {
	allocator := virtual.arena_allocator(&job.arena)
	slice.sort_by(targets, proc(a, b: Target) -> bool {
		return a.place.directory < b.place.directory || a.place.directory == b.place.directory && a.path < b.path
	})
	parts := make([dynamic]Part, allocator)
	first := 0
	for i in 1 ..= len(targets) {
		if i == len(targets) || i - first >= FILES_IN_PART && targets[i].place.directory != targets[i - 1].place.directory {
			append(&parts, Part{job = job, targets = targets[first:i], number = len(parts)})
			first = i
		}
	}
	job.parts = parts[:]
	job.segments = make([]^index.Segment, len(parts), allocator)
	job.unread = len(parts)
	for &part in job.parts {
		service.submit(job.host, read_part, &part, discard_part, .Requested)
	}
}

@(private = "file")
read_part :: proc(part: ^Part, stop: ^cancellation.Token) {
	trace.zone("indexing: read part")
	job := part.job
	if !cancellation.is_cancelled(stop) {
		drafts := make([dynamic]index.Draft, 0, len(part.targets), context.temp_allocator)
		read_targets(job, part.targets, &drafts)
		job.segments[part.number] = index.patch_of(job.host.index_pool, job.base, job.paths, drafts[:])
		part.is_read = true
	}
	if sync.atomic_sub(&job.unread, 1) != 1 {
		return
	}
	for read in job.parts {
		if !read.is_read {
			release_job(job)
			return
		}
	}
	added := make([dynamic]^index.Segment, job.host.allocator)
	for &segment in job.segments {
		if segment != nil {
			append(&added, segment)
			segment = nil
		}
	}
	job.update = {changed_paths = job.paths, added = added[:]}
	finish_update(job)
}

@(private = "file")
discard_part :: proc(part: ^Part) {
	if sync.atomic_sub(&part.job.unread, 1) == 1 {
		release_job(part.job)
	}
}

@(private = "file")
finish_update :: proc(job: ^Update_Job) {
	if len(job.paths) > 0 {
		job.next = index.apply_update(job.host.index_pool, job.base, job.update)
		if job.next != nil {
			index.prepare(job.next)
		}
	}
	service.post_to_owner(job.host, publish_update, job, release_job)
}

@(private = "file")
read_targets :: proc(job: ^Update_Job, targets: []Target, drafts: ^[dynamic]index.Draft) {
	reader: workspace.Bulk_Reader
	workspace.init_bulk_reader(&reader, allocator = job.host.allocator)
	defer workspace.destroy_bulk_reader(&reader)
	Placed :: struct {
		job:    ^Update_Job,
		place:  index.Place,
		drafts: ^[dynamic]index.Draft,
	}
	for target in targets {
		if target.open != nil {
			append(drafts, index.draft_file(target.open, target.place, job.settings, context.temp_allocator))
			continue
		}
		placed := Placed{job, target.place, drafts}
		workspace.visit_in_bulk(&reader, target.path, &placed, proc(file: ^syntax.File, placed: ^Placed) {
			append(placed.drafts, index.draft_disk_file(file, placed.place, placed.job.settings, context.temp_allocator))
		}, workspace.OUTLINE_BYTES_PER_CODE_BYTE)
	}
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
	service.submit(job.host, release_base, job.base, discard_base)
	job.base = nil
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
release_base :: proc(base: ^index.Snapshot, stop: ^cancellation.Token) {
	index.release(base)
}

@(private = "file")
discard_base :: proc(base: ^index.Snapshot) {
	index.release(base)
}

@(private = "file")
change :: proc(reading: ^Change_Reading, path: string) {
	kept := strings.clone(path, reading.job.host.allocator)
	reading.visited[kept] = true
	append(&reading.paths, kept)
}

@(private = "file")
add_target :: proc(reading: ^Change_Reading, place: index.Place, open: ^syntax.File = nil) {
	allocator := virtual.arena_allocator(&reading.job.arena)
	owned := place
	owned.directory = strings.clone(place.directory, allocator)
	owned.import_path = strings.clone(place.import_path, allocator)
	owned.link = strings.clone(place.link, allocator)
	append(&reading.targets, Target{reading.paths[len(reading.paths) - 1], owned, open})
}

@(private = "file")
read_again :: proc(reading: ^Change_Reading, path, directory: string) {
	change(reading, path)
	name := path[len(workspace.directory_of(path)):]
	place, is_indexed := place_of(reading.job, path, directory)
	if !is_indexed || strings.has_prefix(strings.trim_left(name, `/\`), ".") {
		return
	}
	add_target(reading, place)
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
	slice.sort_by(found[:], proc(a, b: Found_File) -> bool {
		return is_before(a.path, b.path)
	})
	last_directory: string
	for file in found {
		if is_up_to_date(reading, file.path) {
			continue
		}
		directory := workspace.directory_of(file.path)
		if len(reading.paths) >= MAX_PATHS_IN_UPDATE && directory != last_directory {
			append(&reading.job.left, strings.clone(file.path, reading.job.host.allocator))
			continue
		}
		last_directory = directory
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
