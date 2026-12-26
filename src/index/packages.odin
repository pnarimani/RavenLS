package index

import "core:slice"
import "core:strings"

packages :: proc(snapshot: ^Snapshot, prefix: string, allocator := context.allocator) -> []Package {
	found := make([dynamic]Package, allocator)
	numbers := make(map[string]int, context.temp_allocator)
	for part in snapshot.parts {
		segment := part.segment
		for file, i in segment.files {
			if is_hidden(part, File_Id(i)) {
				continue
			}
			row := segment.packages[file.pkg]
			directory := text_of(segment, row.directory)
			if number, is_known := numbers[directory]; is_known {
				if found[number].name == "" {
					found[number].name = text_of(segment, row.name)
				}
				found[number].is_for_target ||= file.is_active
				continue
			}
			numbers[directory] = len(found)
			pkg := package_of(segment, file.pkg)
			pkg.is_for_target = file.is_active
			append(&found, pkg)
		}
	}
	kept := 0
	for candidate in found {
		if matches_prefix(candidate, prefix) {
			found[kept] = candidate
			kept += 1
		}
	}
	resize(&found, kept)
	slice.sort_by(found[:], proc(a, b: Package) -> bool {
		if a.is_in_workspace != b.is_in_workspace {
			return a.is_in_workspace
		}
		return a.directory < b.directory
	})
	return found[:]
}

find_package :: proc(snapshot: ^Snapshot, directory: string) -> (found: Package, ok: bool) {
	key := hash_text(directory)
	#reverse for part in snapshot.parts {
		segment := part.segment
		if !slice.contains(segment.package_keys, key) {
			continue
		}
		for file, i in segment.files {
			if is_hidden(part, File_Id(i)) || text_of(segment, segment.packages[file.pkg].directory) != directory {
				continue
			}
			if !ok {
				found, ok = package_of(segment, file.pkg), true
			}
			if file.is_active {
				found.is_for_target = true
				return
			}
		}
	}
	return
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
