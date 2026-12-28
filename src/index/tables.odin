package index

import "../trace"
import "core:mem/virtual"
import "core:slice"
import "core:sync"

@(private)
Tables :: struct {
	once:    sync.Once,
	listed:  []Package,
	latest:  map[string]Package,
	rows:    []Keyed_Package,
	imports: map[u64][]u64,
	files:   map[string][]File_Place,
}

@(private)
File_Place :: struct {
	part: int,
	file: File_Id,
}

@(private)
Keyed_Package :: struct {
	key: u64,
	pkg: Package,
}

prepare :: proc(snapshot: ^Snapshot) {
	sync.once_do(&snapshot.tables.once, build_tables, snapshot)
}

@(private)
tables_of :: proc(snapshot: ^Snapshot) -> ^Tables {
	prepare(snapshot)
	return &snapshot.tables
}

@(private = "file")
build_tables :: proc(data: rawptr) {
	trace.zone("index: build tables")
	snapshot := (^Snapshot)(data)
	context.allocator = virtual.arena_allocator(snapshot.arena)
	list_packages(snapshot)
	find_latest_packages(snapshot)
	key_packages(snapshot)
	gather_imports(snapshot)
	place_files(snapshot)
}

@(private = "file")
list_packages :: proc(snapshot: ^Snapshot) {
	found := make([dynamic]Package)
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
	slice.sort_by(found[:], proc(a, b: Package) -> bool {
		if a.is_in_workspace != b.is_in_workspace {
			return a.is_in_workspace
		}
		return a.directory < b.directory
	})
	snapshot.tables.listed = found[:]
}

@(private = "file")
find_latest_packages :: proc(snapshot: ^Snapshot) {
	snapshot.tables.latest = make(map[string]Package)
	#reverse for part in snapshot.parts {
		segment := part.segment
		for file, i in segment.files {
			if is_hidden(part, File_Id(i)) {
				continue
			}
			directory := text_of(segment, segment.packages[file.pkg].directory)
			known, is_known := &snapshot.tables.latest[directory]
			if !is_known {
				pkg := package_of(segment, file.pkg)
				pkg.is_for_target = file.is_active
				snapshot.tables.latest[directory] = pkg
			} else if file.is_active {
				known.is_for_target = true
			}
		}
	}
}

@(private = "file")
key_packages :: proc(snapshot: ^Snapshot) {
	rows := make([dynamic]Keyed_Package)
	for part in snapshot.parts {
		segment := part.segment
		is_shown := make([]bool, len(segment.packages), context.temp_allocator)
		for file, i in segment.files {
			is_shown[file.pkg] ||= !is_hidden(part, File_Id(i))
		}
		for key, i in segment.package_keys {
			if is_shown[i] {
				append(&rows, Keyed_Package{key, package_of(segment, Package_Id(i))})
			}
		}
	}
	snapshot.tables.rows = rows[:]
}

@(private = "file")
gather_imports :: proc(snapshot: ^Snapshot) {
	gathered := make(map[u64][dynamic]u64, context.temp_allocator)
	for part in snapshot.parts {
		segment := part.segment
		for row in segment.imports {
			if is_hidden(part, row.file) || !segment.files[row.file].is_active {
				continue
			}
			importer := segment.package_keys[segment.files[row.file].pkg]
			imported := &gathered[importer]
			if imported == nil {
				gathered[importer] = make([dynamic]u64, context.temp_allocator)
				imported = &gathered[importer]
			}
			if !slice.contains(imported[:], row.key) {
				append(imported, row.key)
			}
		}
	}
	snapshot.tables.imports = make(map[u64][]u64, len(gathered))
	for importer, imported in gathered {
		snapshot.tables.imports[importer] = slice.clone(imported[:])
	}
}

@(private = "file")
place_files :: proc(snapshot: ^Snapshot) {
	gathered := make(map[string][dynamic]File_Place, context.temp_allocator)
	for part, p in snapshot.parts {
		segment := part.segment
		for file, i in segment.files {
			if is_hidden(part, File_Id(i)) {
				continue
			}
			directory := text_of(segment, segment.packages[file.pkg].directory)
			places := &gathered[directory]
			if places == nil {
				gathered[directory] = make([dynamic]File_Place, context.temp_allocator)
				places = &gathered[directory]
			}
			append(places, File_Place{p, File_Id(i)})
		}
	}
	snapshot.tables.files = make(map[string][]File_Place, len(gathered))
	for directory, places in gathered {
		snapshot.tables.files[directory] = slice.clone(places[:])
	}
}
