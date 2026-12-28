package snapshot

import "../index"
import "../syntax"
import "../trace"
import "../workspace"
import "base:runtime"
import "core:slice"
import "core:sync"

View :: struct {
	settings:        ^workspace.Settings,
	open_files:      []^syntax.File,
	open_by_path:    map[string]^syntax.File,
	listings:        ^workspace.Listings,
	sources:         ^workspace.Sources,
	index:           ^index.Snapshot,
	allocator:       runtime.Allocator,
	reference_count: int,
}

create :: proc(contents: View, allocator := context.allocator) -> ^View {
	trace.zone("snapshot: create view")
	view := new(View, allocator)
	view^ = contents
	use_open_files(view, slice.clone(contents.open_files, allocator), allocator)
	for file in view.open_files {
		syntax.retain(file)
	}
	workspace.retain_settings(view.settings)
	workspace.retain_listings(view.listings)
	if view.index != nil {
		index.retain(view.index)
	}
	view.allocator = allocator
	view.reference_count = 1
	return view
}

reconfigured :: proc(view: ^View, configuration: int) -> ^View {
	trace.zone("snapshot: reconfigure")
	contents := view^
	contents.settings = workspace.settings_of_configuration(view.settings, configuration)
	contents.listings = workspace.listings_for(view.listings, contents.settings.target)
	return create(contents, view.allocator)
}

retain :: proc(view: ^View) -> ^View {
	sync.atomic_add(&view.reference_count, 1)
	return view
}

release :: proc(view: ^View) {
	if sync.atomic_sub(&view.reference_count, 1) != 1 {
		return
	}
	for file in view.open_files {
		syntax.release(file)
	}
	delete(view.open_files, view.allocator)
	delete(view.open_by_path)
	workspace.release_settings(view.settings)
	workspace.release_listings(view.listings)
	if view.index != nil {
		index.release(view.index)
	}
	free(view, view.allocator)
}

use_open_files :: proc(view: ^View, files: []^syntax.File, allocator := context.allocator) {
	view.open_files = files
	view.open_by_path = make(map[string]^syntax.File, len(files), allocator)
	for file in files {
		view.open_by_path[file.path] = file
	}
}

find_open_file :: proc(view: ^View, path: string) -> ^syntax.File {
	return view.open_by_path[path]
}

package_files :: proc(view: ^View, directory: string) -> []string {
	return workspace.package_files(view.listings, directory)
}
