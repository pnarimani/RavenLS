package index

import "../trace"
import "core:slice"

Importers :: distinct map[u64]bool

@(private)
Keyed_File :: struct {
	key:  u64,
	file: File_Id,
}

importers_of :: proc(snapshot: ^Snapshot, directory: string, allocator := context.allocator) -> Importers {
	return walk_importers(snapshot, directory, false, allocator)
}

packages_reaching :: proc(snapshot: ^Snapshot, directory: string, allocator := context.allocator) -> Importers {
	return walk_importers(snapshot, directory, true, allocator)
}

files_importing :: proc(snapshot: ^Snapshot, directory: string, allocator := context.allocator) -> map[string]bool {
	files := make(map[string]bool, allocator)
	key := hash_text(directory)
	for part in snapshot.parts {
		segment := part.segment
		for row in rows_with_key(segment.imports, segment.import_filter, key) {
			if !is_hidden(part, row.file) {
				files[text_of(segment, segment.files[row.file].path)] = true
			}
		}
	}
	return files
}

packages_imported_by :: proc(snapshot: ^Snapshot, packages: Importers, allocator := context.allocator) -> Importers {
	reached := make(Importers, allocator)
	for key in packages {
		reached[key] = true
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
	return reached
}

@(private = "file")
walk_importers :: proc(snapshot: ^Snapshot, directory: string, includes_inactive: bool, allocator := context.allocator) -> Importers {
	trace.zone("index: walk importers", directory)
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
				if is_hidden(part, row.file) || !includes_inactive && !segment.files[row.file].is_active {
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

pausing_packages :: proc(snapshot: ^Snapshot, allocator := context.allocator) -> []string {
	found := make([dynamic]string, allocator)
	for part in snapshot.parts {
		segment := part.segment
		for file, i in segment.files {
			if !file.pauses || is_hidden(part, File_Id(i)) {
				continue
			}
			directory := text_of(segment, segment.packages[file.pkg].directory)
			if !slice.contains(found[:], directory) {
				append(&found, directory)
			}
		}
	}
	return found[:]
}

programs_importing :: proc(snapshot: ^Snapshot, directory: string, allocator := context.allocator) -> []string {
	trace.zone("index: programs importing", directory)
	importers := importers_of(snapshot, directory, context.temp_allocator)
	imported := make(map[u64]bool, context.temp_allocator)
	for key in importers {
		imported[key] = is_imported_in_workspace(snapshot, key)
	}
	programs := make([dynamic]string, allocator)
	for part in snapshot.parts {
		segment := part.segment
		for file, i in segment.files {
			row := segment.packages[file.pkg]
			key := segment.package_keys[file.pkg]
			if !row.is_in_workspace || is_hidden(part, File_Id(i)) || key not_in importers {
				continue
			}
			if !imported[key] || declares_main(segment, file) {
				append(&programs, text_of(segment, row.directory))
			}
		}
	}
	return programs[:]
}

@(private = "file")
is_imported_in_workspace :: proc(snapshot: ^Snapshot, key: u64) -> bool {
	for part in snapshot.parts {
		segment := part.segment
		for row in rows_with_key(segment.imports, segment.import_filter, key) {
			pkg := segment.files[row.file].pkg
			if !is_hidden(part, row.file) && segment.files[row.file].is_active && segment.packages[pkg].is_in_workspace && segment.package_keys[pkg] != key {
				return true
			}
		}
	}
	return false
}

@(private = "file")
declares_main :: proc(segment: ^Segment, file: File) -> bool {
	for entry in segment.entries[file.first_entry:][:file.entry_count] {
		symbol := segment.symbols[entry]
		if symbol.kind == .Procedure && text_of(segment, segment.names[symbol.name]) == "main" {
			return true
		}
	}
	return false
}

is_importer :: proc(importers: Importers, directory: string) -> bool {
	return hash_text(directory) in importers
}

imported_packages :: proc(snapshot: ^Snapshot, directories: []string, allocator := context.allocator) -> []Package {
	trace.zone("index: imported packages")
	reached := make(map[u64]bool, context.temp_allocator)
	for directory in directories {
		reached[hash_text(directory)] = true
	}
	for has_grown := true; has_grown; {
		has_grown = false
		for part in snapshot.parts {
			segment := part.segment
			for row in segment.imports {
				if row.key not_in reached && !is_hidden(part, row.file) && segment.files[row.file].is_active && segment.package_keys[segment.files[row.file].pkg] in reached {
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
