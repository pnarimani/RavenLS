package index

import "../trace"
import "core:mem/virtual"
import "core:slice"
import "core:strings"
import "core:sync"

@(private)
Tables :: struct {
	once:        sync.Once,
	listed:      []Package,
	rows:        []Keyed_Package,
	imports:     map[u64][]u64,
	directories: map[string]Directory,
}

@(private)
Directory :: struct {
	places: []File_Place,
	listed: Package,
	latest: Package,
	rows:   []Keyed_Package,
	key:    u64,
	imports: []u64,
}

@(private)
File_Place :: struct {
	segment: ^Segment,
	file:    File_Id,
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

@(private)
carry_tables :: proc(previous, next: ^Snapshot, update: Update) {
	Carried :: struct {
		previous, next: ^Snapshot,
		update:         Update,
	}
	carried := Carried{previous, next, update}
	sync.once_do(&next.tables.once, proc(data: rawptr) {
		carried := (^Carried)(data)
		change_tables(carried.previous, carried.next, carried.update)
	}, &carried)
}

@(private = "file")
build_tables :: proc(data: rawptr) {
	trace.zone("index: build tables")
	snapshot := (^Snapshot)(data)
	context.allocator = virtual.arena_allocator(snapshot.arena)
	gathered := make(map[string][dynamic]File_Place, context.temp_allocator)
	for part in snapshot.parts {
		segment := part.segment
		for _, i in segment.files {
			if !is_hidden(part, File_Id(i)) {
				gather_place(&gathered, segment, File_Id(i))
			}
		}
	}
	snapshot.tables.directories = make(map[string]Directory, len(gathered))
	describe_directories(snapshot, &gathered)
	assemble(snapshot)
}

@(private = "file")
change_tables :: proc(previous, next: ^Snapshot, update: Update) {
	trace.zone("index: change tables")
	context.allocator = virtual.arena_allocator(next.arena)
	shown := make(map[^Segment]Part, len(next.parts), context.temp_allocator)
	for part in next.parts {
		shown[part.segment] = part
	}

	dirty := make(map[string]bool, context.temp_allocator)
	for part in previous.parts {
		segment := part.segment
		if segment not_in shown {
			for row in segment.packages {
				dirty[text_of(segment, row.directory)] = true
			}
			continue
		}
		for path in update.changed_paths {
			if id, is_found := find_file(segment, path); is_found {
				dirty[text_of(segment, segment.packages[segment.files[id].pkg].directory)] = true
			}
		}
	}
	added := make(map[string][dynamic]File_Place, context.temp_allocator)
	if update.added != nil {
		for file, i in update.added.files {
			directory := text_of(update.added, update.added.packages[file.pkg].directory)
			dirty[directory] = true
			gather_place(&added, update.added, File_Id(i))
		}
	}

	next.tables.directories = make(map[string]Directory, len(previous.tables.directories) + len(added))
	for directory, known in previous.tables.directories {
		if directory in dirty {
			continue
		}
		kept := known
		kept.places = slice.clone(known.places)
		kept.rows = slice.clone(known.rows)
		kept.imports = slice.clone(known.imports)
		next.tables.directories[kept.latest.directory] = kept
	}

	gathered := make(map[string][dynamic]File_Place, context.temp_allocator)
	for directory in dirty {
		if known, is_known := previous.tables.directories[directory]; is_known {
			for place in known.places {
				if part, is_shown := shown[place.segment]; is_shown && place.segment != update.added && !is_hidden(part, place.file) {
					gather_place(&gathered, place.segment, place.file)
				}
			}
		}
		for place in added[directory] or_else {} {
			gather_place(&gathered, place.segment, place.file)
		}
	}
	describe_directories(next, &gathered)
	assemble(next)
}

@(private = "file")
gather_place :: proc(gathered: ^map[string][dynamic]File_Place, segment: ^Segment, file: File_Id) {
	directory := text_of(segment, segment.packages[segment.files[file].pkg].directory)
	places := &gathered[directory]
	if places == nil {
		gathered[directory] = make([dynamic]File_Place, context.temp_allocator)
		places = &gathered[directory]
	}
	append(places, File_Place{segment, file})
}

@(private = "file")
describe_directories :: proc(snapshot: ^Snapshot, gathered: ^map[string][dynamic]File_Place) {
	wanted := make(map[File_Place]string, context.temp_allocator)
	segments := make(map[^Segment]bool, context.temp_allocator)
	for directory, places in gathered {
		for place in places {
			wanted[place] = directory
			segments[place.segment] = true
		}
	}

	imports := make(map[string][dynamic]u64, context.temp_allocator)
	for segment in segments {
		for row in segment.imports {
			directory := wanted[File_Place{segment, row.file}] or_continue
			if !segment.files[row.file].is_active {
				continue
			}
			imported := &imports[directory]
			if imported == nil {
				imports[directory] = make([dynamic]u64, context.temp_allocator)
				imported = &imports[directory]
			}
			if !slice.contains(imported[:], row.key) {
				append(imported, row.key)
			}
		}
	}

	for directory, places in gathered {
		described := Directory{places = slice.clone(places[:])}
		rows := make([dynamic]Keyed_Package, context.temp_allocator)
		latest_segment: ^Segment
		for place, i in places {
			segment := place.segment
			file := segment.files[place.file]
			if i == 0 {
				described.listed = package_of(segment, file.pkg)
				described.key = segment.package_keys[file.pkg]
			} else if described.listed.name == "" {
				described.listed.name = text_of(segment, segment.packages[file.pkg].name)
			}
			described.listed.is_for_target ||= file.is_active
			if segment != latest_segment {
				latest_segment = segment
				for_target := described.latest.is_for_target
				described.latest = package_of(segment, file.pkg)
				described.latest.is_for_target = for_target
				append(&rows, Keyed_Package{segment.package_keys[file.pkg], package_of(segment, file.pkg)})
			}
			described.latest.is_for_target ||= file.is_active
		}
		described.rows = slice.clone(rows[:])
		if found, has_imports := imports[directory]; has_imports {
			described.imports = slice.clone(found[:])
		}
		snapshot.tables.directories[described.latest.directory] = described
	}
}

@(private = "file")
assemble :: proc(snapshot: ^Snapshot) {
	listed := make([dynamic]Package, 0, len(snapshot.tables.directories))
	rows := make([dynamic]Keyed_Package, 0, len(snapshot.tables.directories))
	snapshot.tables.imports = make(map[u64][]u64, len(snapshot.tables.directories))
	for _, described in snapshot.tables.directories {
		append(&listed, described.listed)
		append(&rows, ..described.rows)
		if len(described.imports) > 0 {
			snapshot.tables.imports[described.key] = described.imports
		}
	}
	slice.sort_by(listed[:], proc(a, b: Package) -> bool {
		if a.is_in_workspace != b.is_in_workspace {
			return a.is_in_workspace
		}
		return a.directory < b.directory
	})
	slice.sort_by(rows[:], proc(a, b: Keyed_Package) -> bool {
		return strings.compare(a.pkg.directory, b.pkg.directory) < 0
	})
	snapshot.tables.listed = listed[:]
	snapshot.tables.rows = rows[:]
}
