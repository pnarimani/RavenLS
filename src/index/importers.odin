package index

import "core:slice"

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

imported_packages :: proc(snapshot: ^Snapshot, directories: []string, allocator := context.allocator) -> []Package {
	reached := make(map[u64]bool, context.temp_allocator)
	for directory in directories {
		reached[hash_text(directory)] = true
	}
	for has_grown := true; has_grown; {
		has_grown = false
		for part in snapshot.parts {
			segment := part.segment
			for row in segment.imports {
				if row.key not_in reached && !is_hidden(part, row.file) && segment.package_keys[segment.files[row.file].pkg] in reached {
					reached[row.key] = true
					has_grown = true
				}
			}
		}
	}
	found := make([dynamic]Package, allocator)
	for part in snapshot.parts {
		segment := part.segment
		for key, i in segment.package_keys {
			if key in reached {
				append(&found, package_of(segment, Package_Id(i)))
			}
		}
	}
	return found[:]
}

@(private)
keys_of_imports :: proc(collector: ^Collector) -> []u64 {
	keys := make([dynamic]u64, 0, len(collector.imported))
	for &imported in collector.imported {
		if directory := resolved_directory(collector, &imported); directory != "" {
			append(&keys, hash_text(directory))
		}
	}
	return keys[:]
}

@(private)
sort_imports :: proc(rows: []Keyed_File) {
	slice.sort_by(rows, proc(a, b: Keyed_File) -> bool {
		return a.key < b.key || a.key == b.key && a.file < b.file
	})
}
