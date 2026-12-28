package snapshot

import "../syntax"
import "../workspace"

Request_Files :: struct {
	view:    ^View,
	held:    [dynamic]^syntax.File,
	by_path: map[string]^syntax.File,
	pinned:  map[string]^syntax.File,
	trusted: [dynamic]Trusted_Files,
}

Trusted_Files :: struct {
	directory: string,
	files:     []^syntax.File,
}

begin_files :: proc(view: ^View, allocator := context.allocator) -> Request_Files {
	return {view, make([dynamic]^syntax.File, allocator), make(map[string]^syntax.File, allocator), make(map[string]^syntax.File, allocator), make([dynamic]Trusted_Files, allocator)}
}

drop_files :: proc(files: ^Request_Files) {
	for file in files.held {
		workspace.return_source(files.view.sources, file)
	}
	clear(&files.held)
	clear(&files.by_path)
}

end_files :: proc(files: ^Request_Files) {
	drop_files(files)
	for _, file in files.pinned {
		syntax.release(file)
	}
	delete(files.pinned)
	files.pinned = nil
	delete(files.held)
	delete(files.by_path)
	delete(files.trusted)
	files.held = nil
	files.by_path = nil
	files.trusted = nil
}

hold_file :: proc(files: ^Request_Files, path: string) -> ^syntax.File {
	if file := find_held_file(files, path); file != nil {
		return file
	}
	file := find_trusted_file(files, path)
	if file != nil {
		syntax.retain(file)
	} else {
		file = workspace.load_source(files.view.sources, path)
	}
	if file != nil {
		append(&files.held, file)
		files.by_path[file.path] = file
	}
	return file
}

pin_file :: proc(files: ^Request_Files, file: ^syntax.File) {
	if file.path not_in files.pinned {
		files.pinned[file.path] = syntax.retain(file)
	}
}

trust_files :: proc(files: ^Request_Files, directory: string, trusted: []^syntax.File) {
	append(&files.trusted, Trusted_Files{directory, trusted})
}

forget_trusted_files :: proc(files: ^Request_Files) {
	clear(&files.trusted)
}

visit_file :: proc(files: ^Request_Files, path: string, data: ^$T, visit: proc(file: ^syntax.File, data: ^T)) -> bool {
	file := find_held_file(files, path)
	if file == nil {
		file = find_trusted_file(files, path)
	}
	if file != nil {
		visit(file, data)
		return true
	}
	file = workspace.load_source(files.view.sources, path)
	if file == nil {
		return false
	}
	defer workspace.return_source(files.view.sources, file)
	visit(file, data)
	return true
}

@(private = "file")
find_held_file :: proc(files: ^Request_Files, path: string) -> ^syntax.File {
	if file := find_open_file(files.view, path); file != nil {
		return file
	}
	if file, is_pinned := files.pinned[path]; is_pinned {
		return file
	}
	return files.by_path[path]
}

@(private = "file")
find_trusted_file :: proc(files: ^Request_Files, path: string) -> ^syntax.File {
	for trusted in files.trusted {
		if !workspace.is_inside(path, trusted.directory) {
			continue
		}
		for file in trusted.files {
			if file.path == path {
				return file
			}
		}
	}
	return nil
}
