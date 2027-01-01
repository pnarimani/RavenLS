package snapshot

import "../files"
import "../syntax"

Request_Files :: struct {
	view:        ^View,
	held:        [dynamic]^syntax.File,
	by_path:     map[string]^syntax.File,
	pinned:      map[string]^syntax.File,
	was_changed: bool,
	settled:     int,
	growing:     [dynamic]^syntax.File,
}

begin_files :: proc(view: ^View, allocator := context.allocator) -> Request_Files {
	return {view = view, held = make([dynamic]^syntax.File, allocator), by_path = make(map[string]^syntax.File, allocator), pinned = make(map[string]^syntax.File, allocator), growing = make([dynamic]^syntax.File, allocator)}
}

drop_files :: proc(held: ^Request_Files) {
	for file in held.held {
		give_back(held, file)
	}
	clear(&held.held)
	clear(&held.by_path)
	clear(&held.growing)
	held.settled = 0
}

end_files :: proc(held: ^Request_Files) {
	drop_files(held)
	for _, file in held.pinned {
		syntax.release(file)
	}
	delete(held.pinned)
	held.pinned = nil
	delete(held.held)
	delete(held.by_path)
	delete(held.growing)
	held.held = nil
	held.by_path = nil
	held.growing = nil
}

hold_file :: proc(held: ^Request_Files, path: string) -> ^syntax.File {
	if file := find_held_file(held, path); file != nil {
		return file
	}
	file := read_file(held, path)
	if file != nil {
		append(&held.held, file)
		append(&held.growing, file)
		held.by_path[file.path] = file
	}
	return file
}

memory_held :: proc(held: ^Request_Files) -> int {
	growing := 0
	for i := 0; i < len(held.growing); {
		file := held.growing[i]
		if syntax.is_parsed(file) {
			held.settled += syntax.memory_of(file)
			unordered_remove(&held.growing, i)
			continue
		}
		growing += syntax.memory_of(file)
		i += 1
	}
	return held.settled + growing
}

pin_file :: proc(held: ^Request_Files, file: ^syntax.File) {
	if file.path not_in held.pinned {
		held.pinned[file.path] = syntax.retain(file)
	}
}

visit_file :: proc(held: ^Request_Files, path: string, data: ^$T, visit: proc(file: ^syntax.File, data: ^T)) -> bool {
	if file := find_held_file(held, path); file != nil {
		visit(file, data)
		return true
	}
	file := read_file(held, path)
	if file == nil {
		return false
	}
	defer give_back(held, file)
	visit(file, data)
	return true
}

content_of :: proc(held: ^Request_Files, path: string) -> files.Content_Id {
	if file := find_held_file(held, path); file != nil {
		return file.content
	}
	return 0 if is_edited(held.view, path) else files.content_of(held.view.root, path)
}

@(private = "file")
read_file :: proc(held: ^Request_Files, path: string) -> ^syntax.File {
	view := held.view
	if is_edited(view, path) {
		if file := edited_file(view.edits, path); file != nil {
			return syntax.retain(file)
		}
	}
	file, result := files.read(view.root, path)
	held.was_changed ||= result == .Changed
	return file
}

@(private = "file")
edited_file :: proc(edits: Edits, path: string) -> ^syntax.File {
	if file, is_made := edits.made[path]; is_made {
		return file
	}
	file := edits.create(edits.data, edits.pool, path)
	if file != nil {
		syntax.skip_bodies(file)
		file.content = files.next_content()
		edits.made[file.path] = file
	}
	return file
}

@(private = "file")
give_back :: proc(held: ^Request_Files, file: ^syntax.File) {
	entry := files.entry(held.view.root, file.path)
	syntax.release(file)
	if entry != nil {
		files.measure(held.view.root, entry.path)
	}
}

@(private = "file")
find_held_file :: proc(held: ^Request_Files, path: string) -> ^syntax.File {
	if file := find_open_file(held.view, path); file != nil {
		return file
	}
	if file, is_pinned := held.pinned[path]; is_pinned {
		return file
	}
	return held.by_path[path]
}
