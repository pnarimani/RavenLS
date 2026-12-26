package snapshot

import "../index"
import "../syntax"
import "../workspace"
import "base:runtime"
import "core:slice"
import "core:sync"

Platform :: struct {
	target: workspace.Target,
	index:  ^index.Snapshot,
}

View :: struct {
	settings:        ^workspace.Settings,
	open_files:      []^syntax.File,
	listings:        ^workspace.Listings,
	sources:         ^workspace.Sources,
	index:           ^index.Snapshot,
	platforms:       []Platform,
	pending:         int,
	allocator:       runtime.Allocator,
	reference_count: int,
}

create :: proc(contents: View, allocator := context.allocator) -> ^View {
	view := new(View, allocator)
	view^ = contents
	view.open_files = slice.clone(contents.open_files, allocator)
	for file in view.open_files {
		syntax.retain(file)
	}
	workspace.retain_settings(view.settings)
	workspace.retain_listings(view.listings)
	if view.index != nil {
		index.retain(view.index)
	}
	view.platforms = slice.clone(contents.platforms, allocator)
	for platform in view.platforms {
		if platform.index != nil {
			index.retain(platform.index)
		}
	}
	view.allocator = allocator
	view.reference_count = 1
	return view
}

reconfigured :: proc(view: ^View, configuration: int) -> ^View {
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
	workspace.release_settings(view.settings)
	workspace.release_listings(view.listings)
	if view.index != nil {
		index.release(view.index)
	}
	for platform in view.platforms {
		if platform.index != nil {
			index.release(platform.index)
		}
	}
	delete(view.platforms, view.allocator)
	free(view, view.allocator)
}

find_open_file :: proc(view: ^View, path: string) -> ^syntax.File {
	for file in view.open_files {
		if file.path == path {
			return file
		}
	}
	return nil
}

package_files :: proc(view: ^View, directory: string) -> []string {
	return workspace.package_files(view.listings, directory)
}
