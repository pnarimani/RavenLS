package workspace

import "../syntax"
import "base:runtime"
import "core:slice"
import "core:sync"

View :: struct {
	settings:        ^Settings,
	open_files:      []^syntax.File,
	sources:         ^Sources,
	allocator:       runtime.Allocator,
	reference_count: int,
}

create_view :: proc(settings: ^Settings, open_files: []^syntax.File, sources: ^Sources, allocator := context.allocator) -> ^View {
	view := new(View, allocator)
	view.settings = retain_settings(settings)
	view.open_files = slice.clone(open_files, allocator)
	for file in open_files {
		syntax.retain(file)
	}
	view.sources = sources
	view.allocator = allocator
	view.reference_count = 1
	return view
}

retain_view :: proc(view: ^View) -> ^View {
	sync.atomic_add(&view.reference_count, 1)
	return view
}

release_view :: proc(view: ^View) {
	if sync.atomic_sub(&view.reference_count, 1) != 1 {
		return
	}
	for file in view.open_files {
		syntax.release(file)
	}
	delete(view.open_files, view.allocator)
	release_settings(view.settings)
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
