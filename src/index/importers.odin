package index

import "../workspace"
import "core:slice"
import "core:strings"

Importers :: distinct map[u64]bool

@(private)
Keyed_File :: struct {
	key:  u64,
	file: File_Id,
}

importers_of :: proc(snapshot: ^Snapshot, directory: string, allocator := context.allocator) -> Importers {
	importers := make(Importers, allocator)
	waiting := make([dynamic]u64, context.temp_allocator)
	own_key := hash_text(directory)
	importers[own_key] = true
	append(&waiting, own_key)
	for len(waiting) > 0 {
		imported := pop(&waiting)
		for part in snapshot.parts {
			segment := part.segment
			for row in rows_with_key(segment.imports, segment.import_filter, imported) {
				if is_hidden(part, row.file) {
					continue
				}
				key := segment.package_keys[segment.files[row.file].pkg]
				if key not_in importers {
					importers[key] = true
					append(&waiting, key)
				}
			}
		}
	}
	return importers
}

is_importer :: proc(importers: Importers, directory: string) -> bool {
	return hash_text(directory) in importers
}

@(private)
keys_of_imports :: proc(collector: ^Collector) -> []u64 {
	keys := make([dynamic]u64, 0, len(collector.imported))
	for &imported in collector.imported {
		if !can_reach_workspace(collector.settings, imported.path) {
			continue
		}
		if directory := resolved_directory(collector, &imported); directory != "" {
			append(&keys, hash_text(directory))
		}
	}
	return keys[:]
}

@(private = "file")
can_reach_workspace :: proc(settings: ^workspace.Settings, path: string) -> bool {
	colon := strings.index_byte(path, ':')
	if colon < 0 {
		return path != ""
	}
	for collection in settings.collections {
		if collection.name != path[:colon] {
			continue
		}
		for root in settings.roots {
			if workspace.is_inside(collection.path, root) || workspace.is_inside(root, collection.path) {
				return true
			}
		}
		return false
	}
	return false
}

@(private)
sort_imports :: proc(rows: []Keyed_File) {
	slice.sort_by(rows, proc(a, b: Keyed_File) -> bool {
		return a.key < b.key || a.key == b.key && a.file < b.file
	})
}
