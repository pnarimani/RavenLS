package workspace

import "../cancellation"
import "base:runtime"
import "core:os"
import "core:slice"
import "core:strings"

Walk_Progress :: enum {
	Found,
	Interrupted,
	Finished,
}

Package_Walk :: struct {
	excluded:  []string,
	skipped:   [dynamic]string,
	waiting:   [dynamic]string,
	visited:   map[string]bool,
	allocator: runtime.Allocator,
}

begin_walk :: proc(walk: ^Package_Walk, settings: ^Settings, allocator := context.allocator) {
	walk.allocator = allocator
	walk.excluded = slice.clone(settings.excluded, allocator)
	for &folder in walk.excluded {
		folder = strings.clone(folder, allocator)
	}
	walk.skipped = make([dynamic]string, allocator)
	walk.waiting = make([dynamic]string, allocator)
	walk.visited = make(map[string]bool, allocator)
	#reverse for root in settings.roots {
		append(&walk.waiting, strings.clone(root, allocator))
	}
}

end_walk :: proc(walk: ^Package_Walk) {
	for folder in walk.excluded {
		delete(folder, walk.allocator)
	}
	delete(walk.excluded, walk.allocator)
	for directory in walk.skipped {
		delete(directory, walk.allocator)
	}
	delete(walk.skipped)
	for directory in walk.waiting {
		delete(directory, walk.allocator)
	}
	delete(walk.waiting)
	for directory in walk.visited {
		delete(directory, walk.allocator)
	}
	delete(walk.visited)
	walk^ = {}
}

next_package :: proc(walk: ^Package_Walk, stop: ^cancellation.Token = nil) -> (directory: string, progress: Walk_Progress) {
	for len(walk.waiting) > 0 {
		if stop != nil && cancellation.is_cancelled(stop) {
			return "", .Interrupted
		}
		directory = pop(&walk.waiting)
		if directory in walk.visited {
			delete(directory, walk.allocator)
			continue
		}
		walk.visited[directory] = true
		if visit_folder(walk, directory) {
			return directory, .Found
		}
	}
	return "", .Finished
}

survey_excluded_packages :: proc(settings: ^Settings, stop: ^cancellation.Token = nil, allocator := context.allocator) -> []Surveyed_Package {
	if len(settings.excluded) == 0 {
		return nil
	}
	walk: Package_Walk
	begin_walk(&walk, settings)
	defer end_walk(&walk)
	for {
		if _, progress := next_package(&walk, stop); progress != .Found {
			break
		}
	}
	packages := make([dynamic]Surveyed_Package, allocator)
	for folder in walk.skipped {
		append(&packages, ..survey_packages(folder, stop, allocator))
	}
	return packages[:]
}

survey_collections_outside :: proc(settings: ^Settings, stop: ^cancellation.Token = nil, allocator := context.allocator) -> []Surveyed_Package {
	packages := make([dynamic]Surveyed_Package, allocator)
	for collection in settings.collections {
		if is_inside(collection.path, settings.odin_root) || !is_library(settings, collection.path) {
			continue
		}
		surveyed: for found in survey_packages(collection.path, stop, allocator, settings.excluded) {
			if !is_library(settings, found.directory) || is_inside(found.directory, settings.odin_root) {
				continue
			}
			for known in packages {
				if known.directory == found.directory {
					continue surveyed
				}
			}
			append(&packages, found)
		}
	}
	return packages[:]
}

is_excluded :: proc(excluded: []string, root, directory: string) -> bool {
	previous: string
	for folder := directory; len(folder) > len(root) && folder != previous; folder = directory_of(folder) {
		if is_excluded_folder(excluded, folder_name_of(folder), folder) {
			return true
		}
		previous = folder
	}
	return false
}

@(private)
is_excluded_folder :: proc(excluded: []string, name, path: string) -> bool {
	return slice.contains(excluded, name) || slice.contains(excluded, path)
}

@(private = "file")
visit_folder :: proc(walk: ^Package_Walk, directory: string) -> (holds_code: bool) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD(ignore = walk.allocator == context.temp_allocator)
	entries, _ := read_directory(directory)
	slice.sort_by(entries, proc(a, b: os.File_Info) -> bool {
		return a.name > b.name
	})
	for entry in entries {
		if strings.has_prefix(entry.name, ".") {
			continue
		}
		if is_file_entry(directory, entry) {
			holds_code ||= strings.has_suffix(entry.name, ".odin")
		} else if type_of_entry(directory, entry) == .Directory {
			path := path_of_entry(directory, entry, context.temp_allocator)
			is_skipped := is_excluded_folder(walk.excluded, entry.name, path)
			append(&walk.skipped if is_skipped else &walk.waiting, strings.clone(path, walk.allocator))
		}
	}
	return
}
