package snapshot

import "../syntax"
import "../workspace"

Request_Files :: struct {
	view: ^View,
	held: [dynamic]^syntax.File,
}

begin_files :: proc(view: ^View, allocator := context.allocator) -> Request_Files {
	return {view, make([dynamic]^syntax.File, allocator)}
}

drop_files :: proc(files: ^Request_Files) {
	for file in files.held {
		workspace.return_source(files.view.sources, file)
	}
	clear(&files.held)
}

end_files :: proc(files: ^Request_Files) {
	drop_files(files)
	delete(files.held)
	files.held = nil
}

hold_file :: proc(files: ^Request_Files, path: string) -> ^syntax.File {
	if file := find_held_file(files, path); file != nil {
		return file
	}
	file := workspace.load_source(files.view.sources, path)
	if file != nil {
		append(&files.held, file)
	}
	return file
}

visit_file :: proc(files: ^Request_Files, path: string, data: ^$T, visit: proc(file: ^syntax.File, data: ^T)) -> bool {
	if file := find_held_file(files, path); file != nil {
		visit(file, data)
		return true
	}
	file := workspace.load_source(files.view.sources, path)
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
	for file in files.held {
		if file.path == path {
			return file
		}
	}
	return nil
}
