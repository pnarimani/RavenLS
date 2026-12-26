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

relative_path :: proc(from, to: string, allocator := context.allocator) -> (relative: string, ok: bool) {
	volume := volume_of(from)
	if !strings.equal_fold(volume, volume_of(to)) {
		return "", false
	}
	start, target := strings.trim_right(from, `/\`), strings.trim_right(to, `/\`)
	shared := len(volume)
	for i in shared ..= min(len(start), len(target)) {
		is_end_of_start := i == len(start) || is_slash(start[i])
		is_end_of_target := i == len(target) || is_slash(target[i])
		if is_end_of_start && is_end_of_target {
			shared = i
		}
		if i == len(start) || i == len(target) || start[i] != target[i] {
			break
		}
	}
	path := strings.builder_make(allocator)
	for i in shared ..< len(start) {
		if is_slash(start[i]) {
			strings.write_string(&path, "../")
		}
	}
	for i in shared ..< len(target) {
		if !is_slash(target[i]) {
			strings.write_byte(&path, target[i])
		} else if i > shared {
			strings.write_byte(&path, '/')
		}
	}
	return strings.trim_right(strings.to_string(path), "/"), true
}

@(private)
volume_of :: proc(path: string) -> string {
	when ODIN_OS == .Windows {
		if len(path) >= 2 && path[1] == ':' {
			return path[:2]
		}
		if len(path) >= 2 && is_slash(path[0]) && is_slash(path[1]) {
			server := strings.index_any(path[2:], `/\`)
			if server < 0 {
				return path
			}
			share := strings.index_any(path[2 + server + 1:], `/\`)
			return path if share < 0 else path[:2 + server + 1 + share]
		}
	}
	return ""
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
