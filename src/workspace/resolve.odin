package workspace

import "core:os"
import "core:strings"

resolve_path :: proc(settings: ^Settings, directory, path: string, allocator := context.allocator) -> (resolved: string, ok: bool) {
	inside := path[strings.index_byte(path, ':') + 1:]
	if inside == "" || strings.contains_rune(path, '\\') {
		return "", false
	}
	return resolve_import(settings, directory, path, allocator)
}

directory_of :: proc(path: string) -> string {
	folder, _ := os.split_path(path)
	return path if folder == "" && os.is_absolute_path(path) else folder
}

folder_name_of :: proc(directory: string) -> string {
	return directory[last_separator(directory) + 1:]
}

inside_of :: proc(path, directory: string) -> (rest: string, ok: bool) {
	if directory == "" || !strings.has_prefix(path, directory) {
		return "", false
	}
	rest = path[len(directory):]
	if rest == "" || is_slash(directory[len(directory) - 1]) {
		return rest, true
	}
	if !is_slash(rest[0]) {
		return "", false
	}
	return rest[1:], true
}

exists :: proc(path: string) -> bool {
	_, is_there := stamp_of(path)
	return is_there
}

relative_path :: proc(from, to: string, allocator := context.allocator) -> string {
	shared := 0
	for i in 0 ..= min(len(from), len(to)) {
		is_end_of_from := i == len(from) || is_slash(from[i])
		is_end_of_to := i == len(to) || is_slash(to[i])
		if is_end_of_from && is_end_of_to {
			shared = i
		}
		if i == len(from) || i == len(to) || from[i] != to[i] {
			break
		}
	}
	path := strings.builder_make(allocator)
	for i in shared ..< len(from) {
		if is_slash(from[i]) {
			strings.write_string(&path, "../")
		}
	}
	for i in shared ..< len(to) {
		if !is_slash(to[i]) {
			strings.write_byte(&path, to[i])
		} else if i > shared {
			strings.write_byte(&path, '/')
		}
	}
	return strings.trim_right(strings.to_string(path), "/")
}

@(private)
is_slash :: proc(character: byte) -> bool {
	return character == '/' || character == '\\'
}

last_separator :: proc(path: string) -> int {
	for i := len(path) - 1; i >= 0; i -= 1 {
		if is_slash(path[i]) {
			return i
		}
	}
	return -1
}
