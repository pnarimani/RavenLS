package index

import "../arenas"
import "../cancellation"
import "../syntax"
import "../trace"
import "../workspace"
import "core:os"
import "core:slice"
import "core:strings"

@(private = "file")
CHUNK_BYTES :: 1 << 20
@(private = "file")
MAX_FILES_IN_CHUNK :: 128

Source :: struct {
	place: Place,
	path:  string,
	size:  int,
	group: string,
}

Source_Chunk :: struct {
	sources: []Source,
	size:    int,
}

find_sources :: proc(settings: ^workspace.Settings, collections: []workspace.Collection, stop: ^cancellation.Token = nil, allocator := context.allocator) -> []Source {
	trace.zone("index: find sources")
	places := make(map[string]Place, context.temp_allocator)
	surveyed := make([dynamic]workspace.Surveyed_Package, context.temp_allocator)
	longest_first := slice.clone(collections, context.temp_allocator)
	slice.stable_sort_by(longest_first, proc(a, b: workspace.Collection) -> bool {
		return len(a.path) > len(b.path)
	})
	for collection in longest_first {
		for pkg in workspace.survey_packages(collection.path, stop, allocator, excluded_below(settings, collection.path)) {
			if pkg.directory not_in places {
				places[pkg.directory] = {pkg.directory, import_path_in(collection.name, pkg.name, allocator), false, false, ""}
				append(&surveyed, pkg)
			}
		}
	}
	for root in settings.roots {
		for pkg in workspace.survey_packages(root, stop, allocator, settings.excluded) {
			if pkg.directory in places {
				place := &places[pkg.directory]
				place.is_in_workspace = true
			} else {
				places[pkg.directory] = {pkg.directory, "", true, false, link_to(settings, root, pkg, allocator)}
				append(&surveyed, pkg)
			}
		}
	}

	sources := make([dynamic]Source, allocator)
	has_owner := make(map[string]bool, context.temp_allocator)
	for pkg in surveyed {
		for file in pkg.files {
			directory := workspace.directory_of(file.path)
			is_linked := directory != pkg.directory
			if !is_linked || directory not_in places && file.path not_in has_owner {
				if is_linked {
					has_owner[file.path] = true
				}
				place := places[pkg.directory]
				append(&sources, Source{place, file.path, file.size, group_of(settings, place.directory, place.is_in_workspace)})
			}
		}
	}
	slice.stable_sort_by(sources[:], proc(a, b: Source) -> bool {
		if a.place.is_in_workspace != b.place.is_in_workspace {
			return a.place.is_in_workspace
		}
		return a.group < b.group
	})
	return sources[:]
}

divide_sources :: proc(sources: []Source, allocator := context.allocator) -> (chunks: []Source_Chunk, workspace_chunks: int) {
	trace.zone("index: divide sources")
	divided := make([dynamic]Source_Chunk, allocator)
	first, size := 0, 0
	for source, i in sources {
		size += source.size
		is_last := i == len(sources) - 1
		is_last_of_group := is_last || sources[i + 1].group != source.group
		is_last_of_package := is_last || sources[i + 1].place.directory != source.place.directory
		is_last_of_workspace := source.place.is_in_workspace && (is_last || !sources[i + 1].place.is_in_workspace)
		is_full := size >= CHUNK_BYTES || i - first + 1 >= MAX_FILES_IN_CHUNK
		if is_full && is_last_of_package || is_last_of_group || is_last_of_workspace {
			append(&divided, Source_Chunk{sources[first:i + 1], size})
			workspace_chunks += 1 if source.place.is_in_workspace else 0
			first, size = i + 1, 0
		}
	}
	slice.stable_sort_by(divided[workspace_chunks:], proc(a, b: Source_Chunk) -> bool {
		return a.size > b.size
	})
	return divided[:], workspace_chunks
}

read_sources :: proc(pool: ^arenas.Pool, reader: ^workspace.Bulk_Reader, settings: ^workspace.Settings, sources: []Source, stops: ..^cancellation.Token) -> ^Segment {
	trace.zone("index: read sources")
	Visit :: struct {
		settings: ^workspace.Settings,
		source:   Source,
		drafts:   ^[dynamic]Draft,
	}

	drafts := make([dynamic]Draft, 0, len(sources), context.temp_allocator)
	for source in sources {
		for stop in stops {
			if cancellation.is_cancelled(stop) {
				return nil
			}
		}
		is_in_workspace := source.place.is_in_workspace
		if !is_in_workspace && !is_for_target(source.path, settings.target) {
			append(&drafts, draft_unread(source.path, source.place))
			continue
		}
		visit := Visit{settings, source, &drafts}
		memory := workspace.TREE_BYTES_PER_CODE_BYTE if is_in_workspace else workspace.OUTLINE_BYTES_PER_CODE_BYTE
		workspace.visit_in_bulk(reader, source.path, &visit, proc(file: ^syntax.File, visit: ^Visit) {
			if !visit.source.place.is_in_workspace {
				trace.zone("index: outline", file.path)
				_ = syntax.outline(file)
			}
			append(visit.drafts, draft_file(file, visit.source.place, visit.settings, context.temp_allocator))
		}, memory)
	}
	return create_segment(pool, drafts[:])
}

excluded_below :: proc(settings: ^workspace.Settings, directory: string) -> []string {
	for root in settings.roots {
		if _, is_inside := path_inside(root, directory); is_inside {
			return settings.excluded
		}
	}
	return nil
}

path_inside :: proc(root, directory: string) -> (inside: string, ok: bool) {
	rest := workspace.inside_of(directory, root) or_return
	inside, _ = strings.replace_all(rest, `\`, "/", context.temp_allocator)
	for folder in strings.split(inside, "/", context.temp_allocator) {
		if strings.has_prefix(folder, ".") {
			return "", false
		}
	}
	return inside, true
}

import_path_in :: proc(collection, name: string, allocator := context.allocator) -> string {
	return strings.concatenate({collection, ":", name if name != "" else "."}, allocator)
}

@(private = "file")
link_to :: proc(settings: ^workspace.Settings, root: string, pkg: workspace.Surveyed_Package, allocator := context.allocator) -> string {
	for other in settings.roots {
		if workspace.is_inside(pkg.directory, other) {
			return ""
		}
	}
	joined, _ := os.join_path({root, pkg.name}, allocator)
	return joined
}

@(private = "file")
is_for_target :: proc(path: string, target: workspace.Target) -> bool {
	return workspace.is_package_file(os.base(path), target)
}
