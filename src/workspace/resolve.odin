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
	if trimmed := strings.trim_right(folder, `/\`); trimmed != "" {
		return trimmed
	}
	return folder
}

exists :: proc(path: string) -> bool {
	_, is_there := stamp_of(path)
	return is_there
}
