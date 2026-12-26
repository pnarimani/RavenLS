package indexing

import "../../cancellation"
import "../../index"
import "../../service"
import "../../snapshot"
import "../../syntax"
import "../../workspace"
import "core:slice"
import "core:strings"

SERVICE := service.Service {
	name             = "indexing",
	start            = start,
	settings_changed = settings_changed,
	document_changed = document_changed,
	file_changed     = file_changed,
	platform_wanted  = platform_wanted,
	stop             = stop,
}

@(private)
Indexing :: struct {
	host:        ^service.Host,
	settings:    ^workspace.Settings,
	build:       ^Build,
	current:     ^index.Snapshot,
	pending:     map[string]^syntax.File,
	platforms:   [dynamic]Platform,
	uses:        int,
	is_updating: bool,
}

@(private)
start :: proc(host: ^service.Host) -> rawptr {
	indexing := new(Indexing, host.allocator)
	indexing.host = host
	indexing.pending = make(map[string]^syntax.File, host.allocator)
	indexing.platforms = make([dynamic]Platform, host.allocator)
	return indexing
}

@(private)
stop :: proc(data: rawptr) {
	indexing := (^Indexing)(data)
	forget_pending(indexing)
	delete(indexing.pending)
	forget_platforms(indexing)
	delete(indexing.platforms)
	if indexing.build != nil {
		release_build(indexing.build)
	}
	if indexing.current != nil {
		index.release(indexing.current)
	}
	if indexing.settings != nil {
		workspace.release_settings(indexing.settings)
	}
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
			forget_platforms(indexing)
			want_platforms_of_project(indexing, owner)
			start_platform_builds(indexing, owner)
			start_update(indexing, owner)
			return
		}
	}
	rebuild(indexing, owner)
}

@(private)
rebuild :: proc(indexing: ^Indexing, owner: ^service.Owner) {
	if indexing.build != nil {
		cancellation.cancel(&indexing.build.token)
		release_build(indexing.build)
	}
	indexing.is_updating = false
	indexing.build = start_build(indexing, indexing.settings)
	forget_pending(indexing)
	for file in service.current_view(owner).open_files {
		remember(indexing, file.path, file)
	}
	forget_platforms(indexing)
	want_platforms_of_project(indexing, owner)
}

@(private)
document_changed :: proc(data: rawptr, owner: ^service.Owner, file: ^syntax.File) {
	indexing := (^Indexing)(data)
	remember(indexing, file.path, file)
	give_up_platforms_when_critical(indexing, owner)
	if want_platform_of_file(indexing, file) {
		start_platform_builds(indexing, owner)
		publish_platforms(indexing, owner)
	}
	start_update(indexing, owner)
}

@(private)
file_changed :: proc(data: rawptr, owner: ^service.Owner, path: string) {
	indexing := (^Indexing)(data)
	if snapshot.find_open_file(service.current_view(owner), path) != nil {
		return
	}
	remember(indexing, path, nil)
	start_update(indexing, owner)
}

@(private)
replace_index :: proc(indexing: ^Indexing, owner: ^service.Owner, next: ^index.Snapshot) {
	if indexing.current != nil {
		index.release(indexing.current)
	}
	indexing.current = next
	service.publish_index(owner, index.retain(next))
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
forget_pending :: proc(indexing: ^Indexing) {
	for path, file in indexing.pending {
		if file != nil {
			syntax.release(file)
		}
		delete(path, indexing.host.allocator)
	}
	clear(&indexing.pending)
}

@(private = "file")
gives_same_index :: proc(a, b: ^workspace.Settings) -> bool {
	return slice.equal(a.roots, b.roots) && slice.equal(a.collections, b.collections) && slice.equal(a.excluded, b.excluded) && index.have_same_constants(a, b)
}
