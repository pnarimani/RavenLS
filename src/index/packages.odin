package index

import "../trace"
import "core:strings"

packages :: proc(snapshot: ^Snapshot, prefix: string, allocator := context.allocator) -> []Package {
	trace.zone("index: packages", prefix)
	found := make([dynamic]Package, allocator)
	for candidate in tables_of(snapshot).listed {
		if matches_prefix(candidate, prefix) {
			append(&found, candidate)
		}
	}
	return found[:]
}

find_package :: proc(snapshot: ^Snapshot, directory: string) -> (found: Package, ok: bool) {
	described := tables_of(snapshot).directories[directory] or_return
	return described.latest, true
}

@(private)
matches_prefix :: proc(candidate: Package, prefix: string) -> bool {
	return has_folded_prefix(candidate.name, prefix) || has_folded_prefix(candidate.import_path, prefix) || has_folded_prefix(last_folder(candidate.import_path), prefix) || has_folded_prefix(candidate.import_name, prefix)
}

import_name_of :: proc(directory, import_path: string) -> string {
	name := last_folder(import_path)
	if name == "" || name == "." {
		name = last_folder(directory)
	}
	if name == "" || name[0] >= '0' && name[0] <= '9' {
		return ""
	}
	for i in 0 ..< len(name) {
		if !is_word_byte(name[i]) {
			return ""
		}
	}
	return name
}

@(private)
last_folder :: proc(path: string) -> string {
	return path[strings.last_index_any(path, `:/\`) + 1:]
}
