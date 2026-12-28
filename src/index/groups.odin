package index

import "../arenas"
import "../files"
import "../workspace"
import "core:slice"
import "core:strings"

kept_groups :: proc(before, after: ^workspace.Settings, allocator := context.allocator) -> map[string]bool {
	kept := make(map[string]bool, allocator)
	if !have_same_constants(before, after) {
		return kept
	}
	for collection in before.collections {
		group := group_of(before, collection.path, false)
		if group == "" || group in kept || overlaps_any(group, before.roots) || overlaps_any(group, after.roots) {
			continue
		}
		if slice.equal(collections_of(before, group), collections_of(after, group)) {
			kept[strings.clone(group, allocator)] = true
		}
	}
	return kept
}

group_of :: proc(settings: ^workspace.Settings, directory: string, is_in_workspace: bool) -> (group: string) {
	if is_in_workspace {
		return ""
	}
	if settings.odin_root != "" && workspace.is_inside(directory, settings.odin_root) {
		return settings.odin_root
	}
	for collection in settings.collections {
		if len(collection.path) > len(group) && workspace.is_inside(directory, collection.path) {
			group = collection.path
		}
	}
	return
}

create_carrying :: proc(pool: ^arenas.Pool, base: ^Snapshot, settings: ^workspace.Settings, kept: map[string]bool, segments: []^Segment, revision: files.Revision) -> ^Snapshot {
	parts := make([dynamic]Part, 0, len(base.parts) + len(segments), context.temp_allocator)
	for part in base.parts {
		if carried := keep_files(part, settings, kept); carried.hidden_count < len(part.segment.files) {
			append(&parts, carried)
		}
	}
	for segment in segments {
		append(&parts, Part{segment = segment})
	}
	return create_from_parts(pool, parts[:], revision)
}

@(private = "file")
keep_files :: proc(part: Part, settings: ^workspace.Settings, kept: map[string]bool) -> Part {
	segment := part.segment
	is_kept := make([]bool, len(segment.packages), context.temp_allocator)
	for row, i in segment.packages {
		is_kept[i] = group_of(settings, text_of(segment, row.directory), row.is_in_workspace) in kept
	}
	carried := part
	carried.hidden = make([]u64, (len(segment.files) + 63) / 64, context.temp_allocator)
	copy(carried.hidden, part.hidden)
	for file, i in segment.files {
		if !is_kept[file.pkg] && !is_hidden(carried, File_Id(i)) {
			carried.hidden[i / 64] |= 1 << uint(i % 64)
			carried.hidden_count += 1
		}
	}
	return carried
}

@(private = "file")
overlaps_any :: proc(group: string, roots: []string) -> bool {
	for root in roots {
		if workspace.is_inside(group, root) || workspace.is_inside(root, group) {
			return true
		}
	}
	return false
}

@(private = "file")
collections_of :: proc(settings: ^workspace.Settings, group: string) -> []workspace.Collection {
	found := make([dynamic]workspace.Collection, context.temp_allocator)
	for collection in settings.collections {
		if workspace.is_inside(collection.path, group) || workspace.is_inside(group, collection.path) {
			append(&found, collection)
		}
	}
	slice.sort_by(found[:], proc(a, b: workspace.Collection) -> bool {
		return a.name < b.name
	})
	return found[:]
}
