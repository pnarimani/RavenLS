package indexing

import "../../cancellation"
import "../../index"
import "../../service"
import "../../snapshot"
import "../../syntax"
import "../../trace"
import "../../workspace"
import "core:slice"
import "core:strings"

SERVICE := service.Service {
	name             = "indexing",
	start            = start,
	settings_changed = settings_changed,
	document_changed = document_changed,
	files_changed    = files_changed,
	disk_advanced    = disk_advanced,
	is_busy          = is_busy,
	stop             = stop,
}

@(private)
Indexing :: struct {
	host:        ^service.Host,
	settings:    ^workspace.Settings,
	built:       ^workspace.Settings,
	kept:        map[string]bool,
	described:   map[string]string,
	build:       ^Build,
	current:     ^index.Snapshot,
	pending:     map[string]^syntax.File,
	is_updating: bool,
}

@(private)
start :: proc(host: ^service.Host) -> rawptr {
	indexing := new(Indexing, host.allocator)
	indexing.host = host
	indexing.pending = make(map[string]^syntax.File, host.allocator)
	return indexing
}

@(private)
stop :: proc(data: rawptr) {
	indexing := (^Indexing)(data)
	forget_pending(indexing)
	delete(indexing.pending)
	if indexing.build != nil {
		release_build(indexing.build)
	}
	if indexing.current != nil {
		index.release(indexing.current)
	}
	if indexing.settings != nil {
		workspace.release_settings(indexing.settings)
	}
	if indexing.built != nil {
		workspace.release_settings(indexing.built)
	}
	forget_kept(indexing)
	forget_described(indexing)
	free(indexing, indexing.host.allocator)
}

@(private)
settings_changed :: proc(data: rawptr, owner: ^service.Owner, settings: ^workspace.Settings) {
	indexing := (^Indexing)(data)
	previous := indexing.settings
	indexing.settings = workspace.retain_settings(settings)
	if previous != nil {
		defer workspace.release_settings(previous)
		if gives_same_index(previous, settings) {
			return
		}
	}
	rebuild(indexing, owner)
}

@(private)
rebuild :: proc(indexing: ^Indexing, owner: ^service.Owner) {
	trace.zone("indexing: rebuild")
	if indexing.build != nil {
		cancellation.cancel(&indexing.build.token)
		release_build(indexing.build)
	}
	indexing.is_updating = false
	if indexing.current != nil {
		index.uncover(indexing.current)
	}
	indexing.build = start_build(indexing)
	forget_pending(indexing, true)
	for file in service.current_view(owner).open_files {
		remember(indexing, file.path, file)
	}
}

@(private)
document_changed :: proc(data: rawptr, owner: ^service.Owner, file: ^syntax.File) {
	indexing := (^Indexing)(data)
	remember(indexing, file.path, file)
	start_update(indexing, owner)
}

@(private)
files_changed :: proc(data: rawptr, owner: ^service.Owner, paths: []string) {
	indexing := (^Indexing)(data)
	view := service.current_view(owner)
	for path in paths {
		if snapshot.find_open_file(view, path) == nil {
			remember(indexing, path, nil)
		}
	}
	start_update(indexing, owner)
}

@(private)
disk_advanced :: proc(data: rawptr, owner: ^service.Owner) {
	indexing := (^Indexing)(data)
	if indexing.current != nil {
		cover_if_idle(indexing, owner, indexing.current)
	}
}

@(private)
cover_if_idle :: proc(indexing: ^Indexing, owner: ^service.Owner, snapshot_index: ^index.Snapshot) {
	if indexing.build == nil && !indexing.is_updating && len(indexing.pending) == 0 {
		index.cover(snapshot_index, service.current_view(owner).root.revision)
	}
}

@(private)
is_busy :: proc(data: rawptr) -> bool {
	indexing := (^Indexing)(data)
	return indexing.build != nil || indexing.is_updating || len(indexing.pending) > 0
}

@(private)
replace_index :: proc(indexing: ^Indexing, owner: ^service.Owner, next: ^index.Snapshot) {
	trace.zone("indexing: replace index")
	previous := indexing.current
	indexing.current = next
	service.publish_index(owner, index.retain(next))
	if previous != nil {
		service.submit(indexing.host, release_snapshot, previous, discard_snapshot)
	}
}

@(private = "file")
release_snapshot :: proc(previous: ^index.Snapshot, stop: ^cancellation.Token) {
	trace.zone("indexing: release snapshot")
	index.release(previous)
}

@(private = "file")
discard_snapshot :: proc(previous: ^index.Snapshot) {
	index.release(previous)
}

@(private)
remember :: proc(indexing: ^Indexing, path: string, file: ^syntax.File) {
	waiting, is_waiting := indexing.pending[path]
	if is_waiting && waiting != nil {
		syntax.release(waiting)
	}
	retained := syntax.retain(file) if file != nil else nil
	if is_waiting {
		indexing.pending[path] = retained
	} else {
		indexing.pending[strings.clone(path, indexing.host.allocator)] = retained
	}
}

@(private)
forget_pending :: proc(indexing: ^Indexing, keeps_carried := false) {
	dropped := make([dynamic]string, context.temp_allocator)
	for path in indexing.pending {
		if !keeps_carried || !is_carried(indexing, path) {
			append(&dropped, path)
		}
	}
	for path in dropped {
		kept, file := delete_key(&indexing.pending, path)
		if file != nil {
			syntax.release(file)
		}
		delete(kept, indexing.host.allocator)
	}
}

@(private)
forget_kept :: proc(indexing: ^Indexing) {
	for group in indexing.kept {
		delete(group, indexing.host.allocator)
	}
	delete(indexing.kept)
	indexing.kept = nil
}

@(private)
forget_described :: proc(indexing: ^Indexing) {
	for group, description in indexing.described {
		delete(group, indexing.host.allocator)
		delete(description, indexing.host.allocator)
	}
	delete(indexing.described)
	indexing.described = nil
}

@(private)
is_carried :: proc(indexing: ^Indexing, path: string) -> bool {
	build := indexing.build
	group := index.group_of(indexing.settings, workspace.directory_of(path), false)
	return group in build.candidates if build != nil else group in indexing.kept
}

@(private = "file")
gives_same_index :: proc(a, b: ^workspace.Settings) -> bool {
	return slice.equal(a.roots, b.roots) && slice.equal(a.collections, b.collections) && slice.equal(a.excluded, b.excluded) && index.have_same_constants(a, b)
}
