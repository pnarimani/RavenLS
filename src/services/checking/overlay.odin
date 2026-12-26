package checking

import "../../syntax"
import "../../trace"
import "base:runtime"
import "core:fmt"
import "core:math/rand"
import format "core:odin/tool-format"
import "core:os"
import "core:strings"

Overlay :: struct {
	parent:        string,
	directory:     string,
	index_path:    string,
	replacements:  map[string]Replacement,
	last_number:   int,
	files_written: int,
	allocator:     runtime.Allocator,
}

@(private)
Replacement :: struct {
	id:      syntax.File_Id,
	path:    string,
	is_used: bool,
}

init_overlay :: proc(overlay: ^Overlay, parent := "", allocator := context.allocator) {
	overlay.parent = parent
	overlay.replacements = make(map[string]Replacement, allocator)
	overlay.allocator = allocator
}

destroy_overlay :: proc(overlay: ^Overlay) {
	remove_directory(overlay)
	delete(overlay.replacements)
}

write_overlay :: proc(overlay: ^Overlay, files: []^syntax.File) -> (index_path: string, ok: bool) {
	trace.zone("checking: write overlay")
	trace.note("checking: unsaved files", len(files))
	if len(files) == 0 && overlay.directory == "" {
		return "", true
	}
	if overlay.directory != "" && !os.exists(overlay.index_path) {
		remove_directory(overlay)
	}
	if overlay.directory == "" {
		create_directory(overlay) or_return
	}
	defer if !ok {
		remove_directory(overlay)
	}

	is_index_stale := !os.exists(overlay.index_path)
	for _, &replacement in overlay.replacements {
		replacement.is_used = false
	}
	for file in files {
		replacement := &overlay.replacements[file.path]
		if replacement == nil {
			replacement = add_replacement(overlay, file.path)
			is_index_stale = true
		}
		replacement.is_used = true
		if replacement.id != file.id {
			write(overlay, replacement.path, file.text) or_return
			replacement.id = file.id
		}
	}
	is_index_stale |= remove_unused(overlay)
	if is_index_stale {
		write_index(overlay) or_return
	}
	return active_overlay(overlay), true
}

active_overlay :: proc(overlay: ^Overlay) -> string {
	return overlay.index_path if len(overlay.replacements) > 0 else ""
}

@(private = "file")
create_directory :: proc(overlay: ^Overlay) -> bool {
	parent := overlay.parent
	if parent == "" {
		parent, _ = os.temp_directory(context.temp_allocator)
	}
	for {
		name := fmt.tprintf("%s%d-%x", DIRECTORY_PREFIX, os.get_pid(), rand.uint64())
		directory, _ := os.join_path({parent, name}, context.temp_allocator)
		error := os.make_directory(directory, {.Read_User, .Write_User, .Execute_User})
		if error == .Exist {
			continue
		}
		if error != nil {
			return false
		}
		overlay.directory = strings.clone(directory, overlay.allocator)
		overlay.index_path, _ = os.join_path({directory, "overlay.json"}, overlay.allocator)
		return true
	}
}

@(private = "file")
remove_directory :: proc(overlay: ^Overlay) {
	if overlay.directory == "" {
		return
	}
	_ = os.remove_all(overlay.directory)
	for path, replacement in overlay.replacements {
		delete(path, overlay.allocator)
		delete(replacement.path, overlay.allocator)
	}
	clear(&overlay.replacements)
	delete(overlay.directory, overlay.allocator)
	delete(overlay.index_path, overlay.allocator)
	overlay.directory = ""
	overlay.index_path = ""
}

@(private = "file")
add_replacement :: proc(overlay: ^Overlay, path: string) -> ^Replacement {
	overlay.last_number += 1
	replacement_path, _ := os.join_path({overlay.directory, fmt.tprintf("%d.odin", overlay.last_number)}, overlay.allocator)
	key := strings.clone(path, overlay.allocator)
	overlay.replacements[key] = {path = replacement_path}
	return &overlay.replacements[key]
}

@(private = "file")
remove_unused :: proc(overlay: ^Overlay) -> (any_removed: bool) {
	unused := make([dynamic]string, context.temp_allocator)
	for path, replacement in overlay.replacements {
		if !replacement.is_used {
			append(&unused, path)
		}
	}
	for path in unused {
		key, replacement := delete_key(&overlay.replacements, path)
		_ = os.remove(replacement.path)
		delete(replacement.path, overlay.allocator)
		delete(key, overlay.allocator)
	}
	return len(unused) > 0
}

@(private = "file")
write_index :: proc(overlay: ^Overlay) -> bool {
	index := format.Overlay{make(map[string]string, context.temp_allocator)}
	for path, replacement in overlay.replacements {
		index.replace[path] = replacement.path
	}
	content, error := format.marshal_overlay(index, context.temp_allocator)
	return error == nil && write(overlay, overlay.index_path, string(content))
}

@(private = "file")
write :: proc(overlay: ^Overlay, path, content: string) -> bool {
	overlay.files_written += 1
	return os.write_entire_file(path, content) == nil
}
