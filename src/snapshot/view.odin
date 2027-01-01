package snapshot

import "../arenas"
import "../files"
import "../index"
import "../syntax"
import "../trace"
import "../workspace"
import "base:runtime"
import "core:slice"
import "core:sync"

View :: struct {
	settings:        ^workspace.Settings,
	root:            ^files.Root,
	open_files:      []^syntax.File,
	lone_file:       Lone_File,
	edits:           Edits,
	index:           ^index.Snapshot,
	allocator:       runtime.Allocator,
	reference_count: int,
}

Lone_File :: struct {
	directory: string,
	path:      string,
}

Edits :: struct {
	is_edited: proc(data: rawptr, path: string) -> bool,
	create:    proc(data: rawptr, pool: ^arenas.Pool, path: string) -> ^syntax.File,
	data:      rawptr,
	pool:      ^arenas.Pool,
	made:      ^map[string]^syntax.File,
	except:    string,
}

create :: proc(contents: View, allocator := context.allocator) -> ^View {
	trace.zone("snapshot: create view")
	view := new(View, allocator)
	view^ = contents
	view.root = files.retain(contents.root)
	for file in contents.open_files {
		if files.open_file(view.root, file.path) != file {
			opened := files.open_document(view.root, file)
			files.release(view.root)
			view.root = opened
		}
	}
	view.open_files = list_open_files(view, allocator)
	workspace.retain_settings(view.settings)
	if view.index != nil {
		index.retain(view.index)
	}
	view.allocator = allocator
	view.reference_count = 1
	return view
}

@(private = "file")
list_open_files :: proc(view: ^View, allocator: runtime.Allocator) -> []^syntax.File {
	held := make([dynamic]^syntax.File, 0, len(view.root.open), allocator)
	for entry in view.root.open {
		if !is_edited(view, entry.path) {
			append(&held, entry.open)
		}
	}
	return held[:]
}

reconfigured :: proc(view: ^View, configuration: int) -> ^View {
	trace.zone("snapshot: reconfigure")
	contents := view^
	contents.settings = workspace.settings_of_configuration(view.settings, configuration)
	contents.open_files = nil
	return create(contents, view.allocator)
}

with_file :: proc(view: ^View, file: ^syntax.File, allocator := context.allocator) -> ^View {
	contents := view^
	contents.open_files = {file}
	contents.edits.except = file.path
	return create(contents, allocator)
}

retain :: proc(view: ^View) -> ^View {
	sync.atomic_add(&view.reference_count, 1)
	return view
}

release :: proc(view: ^View) {
	if sync.atomic_sub(&view.reference_count, 1) != 1 {
		return
	}
	delete(view.open_files, view.allocator)
	files.release(view.root)
	workspace.release_settings(view.settings)
	if view.index != nil {
		index.release(view.index)
	}
	free(view, view.allocator)
}

is_edited :: proc(view: ^View, path: string) -> bool {
	return view.edits.is_edited != nil && path != view.edits.except && view.edits.is_edited(view.edits.data, path)
}

find_open_file :: proc(view: ^View, path: string) -> ^syntax.File {
	if is_edited(view, path) {
		return nil
	}
	return files.open_file(view.root, path)
}

package_files :: proc(view: ^View, directory: string, allocator := context.temp_allocator) -> []string {
	if view.lone_file.path != "" && view.lone_file.directory == directory {
		return slice.clone([]string{view.lone_file.path}, allocator)
	}
	return files.package_files(view.root, directory, view.settings.target, allocator)
}
