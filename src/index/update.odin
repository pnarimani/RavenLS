package index

import "../arenas"
import "../trace"
import "core:slice"
import "core:strings"
import "core:sync"

Update :: struct {
	changed_paths: []string,
	dropped:       []^Segment,
	added:         []^Segment,
}

@(private = "file")
MERGE_FACTOR :: 2

plan_update :: proc(pool: ^arenas.Pool, snapshot: ^Snapshot, changed_paths: []string, drafts: []Draft, allocator := context.allocator) -> Update {
	trace.zone("index: plan update")
	trace.note("index: changed files", len(changed_paths))
	merged := slice.to_dynamic(drafts, context.temp_allocator)
	learn_redeclared_names(snapshot, changed_paths, merged[:])
	size := size_of_drafts(drafts)
	dropped := make([dynamic]^Segment, allocator)
	#reverse for part in snapshot.parts {
		if !part.segment.is_patch {
			break
		}
		patch := drafts_of(part, changed_paths)
		patch_size := size_of_drafts(patch)
		if patch_size > size * MERGE_FACTOR {
			break
		}
		size += patch_size
		append(&merged, ..patch)
		append(&dropped, part.segment)
	}
	update := Update {
		changed_paths = changed_paths,
		dropped       = dropped[:],
	}
	if len(merged) > 0 {
		added := create_segment(pool, merged[:])
		added.is_patch = true
		update.added = slice.clone([]^Segment{added}, allocator)
	}
	return update
}

patch_of :: proc(pool: ^arenas.Pool, snapshot: ^Snapshot, changed_paths: []string, drafts: []Draft) -> ^Segment {
	if len(drafts) == 0 {
		return nil
	}
	learn_redeclared_names(snapshot, changed_paths, drafts)
	segment := create_segment(pool, drafts)
	segment.is_patch = true
	return segment
}

release_update :: proc(update: Update) {
	for segment in update.added {
		release_segment(segment)
	}
}

apply_update :: proc(pool: ^arenas.Pool, current: ^Snapshot, update: Update) -> ^Snapshot {
	trace.zone("index: apply update")
	parts := make([dynamic]Part, 0, len(current.parts) + 1, context.temp_allocator)
	for part in current.parts {
		if slice.contains(update.dropped, part.segment) {
			continue
		}
		changed := hide_files(part, update.changed_paths)
		if changed.hidden_count < len(part.segment.files) {
			append(&parts, changed)
		}
	}
	for segment in update.added {
		append(&parts, Part{segment = segment})
	}
	next := create_from_parts(pool, parts[:], sync.atomic_load(&current.revision))
	prepare(current)
	carry_tables(current, next, update)
	return next
}

files_under :: proc(snapshot: ^Snapshot, directories: []string, allocator := context.allocator) -> []string {
	found := make([dynamic]string, allocator)
	wanted := make(map[string]bool, context.temp_allocator)
	for directory in directories {
		wanted[directory] = true
	}
	for part in snapshot.parts {
		for file, i in part.segment.files {
			path := text_of(part.segment, file.path)
			if is_hidden(part, File_Id(i)) {
				continue
			}
			for parent := parent_of(path); parent != ""; parent = parent_of(parent) {
				if parent in wanted {
					append(&found, path)
					break
				}
			}
		}
	}
	return found[:]
}

holding_directories :: proc(snapshot: ^Snapshot, directories: []string, allocator := context.allocator) -> map[string]bool {
	holding := make(map[string]bool, allocator)
	wanted := make(map[string]bool, context.temp_allocator)
	for directory in directories {
		wanted[directory] = true
	}
	for part in snapshot.parts {
		for row in part.segment.packages {
			for directory := text_of(part.segment, row.directory); directory != ""; directory = parent_of(directory) {
				if directory in wanted {
					holding[directory] = true
				}
			}
		}
	}
	return holding
}

place_of_file :: proc(snapshot: ^Snapshot, path: string) -> (place: Place, ok: bool) {
	for part in snapshot.parts {
		id := find_file(part.segment, path) or_continue
		if !is_hidden(part, id) {
			pkg := package_of(part.segment, part.segment.files[id].pkg)
			return {pkg.directory, pkg.import_path, pkg.is_in_workspace, pkg.is_outside, pkg.link}, true
		}
	}
	return
}

@(private = "file")
parent_of :: proc(path: string) -> string {
	return path[:max(0, strings.last_index_any(path, `/\`))]
}

@(private = "file")
hide_files :: proc(part: Part, paths: []string) -> Part {
	changed := part
	for path in paths {
		id := find_file(part.segment, path) or_continue
		if is_hidden(changed, id) {
			continue
		}
		if changed.hidden_count == part.hidden_count {
			changed.hidden = make([]u64, (len(part.segment.files) + 63) / 64, context.temp_allocator)
			copy(changed.hidden, part.hidden)
		}
		changed.hidden[id / 64] |= 1 << (id % 64)
		changed.hidden_count += 1
	}
	return changed
}

@(private)
find_file :: proc(segment: ^Segment, path: string) -> (id: File_Id, ok: bool) {
	low, high := 0, len(segment.files_by_path)
	for low < high {
		middle := low + (high - low) / 2
		candidate := text_of(segment, segment.files[segment.files_by_path[middle]].path)
		if candidate == path {
			return segment.files_by_path[middle], true
		}
		if candidate < path {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return
}

@(private = "file")
learn_redeclared_names :: proc(snapshot: ^Snapshot, changed_paths: []string, drafts: []Draft) {
	for part in snapshot.parts {
		segment := part.segment
		for file, i in segment.files {
			if file.redeclared == {} || is_hidden(part, File_Id(i)) || slice.contains(changed_paths, text_of(segment, file.path)) {
				continue
			}
			directory := text_of(segment, segment.packages[file.pkg].directory)
			for &draft in drafts {
				if draft.place.directory == directory {
					draft.known_in_package += file.redeclared
				}
			}
		}
	}
}

@(private = "file")
size_of_drafts :: proc(drafts: []Draft) -> int {
	size := len(drafts)
	for draft in drafts {
		size += len(draft.declarations)
	}
	return size
}

@(private = "file")
drafts_of :: proc(part: Part, changed_paths: []string) -> []Draft {
	context.allocator = context.temp_allocator
	segment := part.segment
	drafts := make([dynamic]Draft, 0, len(segment.files))
	draft_numbers := make([]int, len(segment.files))
	entry_of_symbol := make([]int, len(segment.symbols))
	for file, i in segment.files {
		path := text_of(segment, file.path)
		draft_numbers[i] = -1
		if is_hidden(part, File_Id(i)) || slice.contains(changed_paths, path) {
			continue
		}
		pkg := package_of(segment, file.pkg)
		draft := Draft {
			path         = path,
			place        = {pkg.directory, pkg.import_path, pkg.is_in_workspace, pkg.is_outside, pkg.link},
			package_name = pkg.name,
			is_active    = file.is_active,
			is_generic   = file.is_generic,
			pauses       = file.pauses,
			length       = file.length,
			redeclared   = file.redeclared,
			filter       = segment.filters[file.first_filter:][:file.filter_length],
			declarations = make([dynamic]Draft_Declaration, 0, file.entry_count),
			links        = make([dynamic]Draft_Link),
			promotions   = make([dynamic]Draft_Promotion),
		}
		for id in segment.entries[file.first_entry:][:file.entry_count] {
			symbol := segment.symbols[id]
			entry_of_symbol[id] = len(draft.declarations)
			append(&draft.declarations, Draft_Declaration {
				name       = text_of(segment, segment.names[symbol.name]),
				signature  = text_of(segment, symbol.signature),
				type       = text_of(segment, symbol.type),
				kind       = symbol.kind,
				flags      = symbol.flags,
				start      = symbol.start,
				end        = symbol.end,
				name_start = symbol.name_start,
				line       = symbol.line,
				column     = symbol.column,
				utf16      = symbol.utf16,
			})
		}
		draft_numbers[i] = len(drafts)
		append(&drafts, draft)
	}
	imports := make([][dynamic]u64, len(drafts))
	for row in segment.imports {
		if number := draft_numbers[row.file]; number >= 0 {
			append(&imports[number], row.key)
		}
	}
	for &draft, i in drafts {
		draft.imports = imports[i][:]
	}
	for link in segment.links {
		symbol := segment.symbols[link.symbol]
		if number := draft_numbers[symbol.file]; number >= 0 && (symbol.kind == .Procedure_Group || symbol.kind == .Union) {
			append(&drafts[number].links, Draft_Link{owner = entry_of_symbol[link.symbol], key = link.key})
		}
	}
	for promotion in segment.promotions {
		if number := draft_numbers[segment.symbols[promotion.owner].file]; number >= 0 {
			append(&drafts[number].promotions, Draft_Promotion{entry_of_symbol[promotion.owner], text_of(segment, promotion.type)})
		}
	}
	return drafts[:]
}
