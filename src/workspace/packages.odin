package workspace

import "../cancellation"
import "core:os"
import "core:slice"
import "core:strings"

Package :: struct {
	name:      string,
	directory: string,
}

list_package_files :: proc(directory: string, target: Target, allocator := context.allocator) -> []string {
	files := make([dynamic]string, allocator)
	canonical_directory := canonical_path(directory, context.temp_allocator)
	for entry in read_directory(canonical_directory) {
		if is_package_file(entry.name, target) && type_of_entry(canonical_directory, entry) == .Regular {
			append(&files, path_of_entry(canonical_directory, entry, allocator))
		}
	}
	slice.sort(files[:])
	return slice.unique(files[:])
}

list_packages :: proc(root: string, stop: ^cancellation.Token = nil, allocator := context.allocator) -> []Package {
	search := Package_Search {
		stop     = stop,
		packages = make([dynamic]Package, allocator),
		visited  = make(map[string]bool, context.temp_allocator),
	}
	collect_packages(&search, canonical_path(root, context.temp_allocator), "")
	return search.packages[:]
}

@(private = "file")
Package_Search :: struct {
	stop:     ^cancellation.Token,
	packages: [dynamic]Package,
	visited:  map[string]bool,
}

@(private = "file")
collect_packages :: proc(search: ^Package_Search, directory, name: string) {
	if directory in search.visited || search.stop != nil && cancellation.is_cancelled(search.stop) {
		return
	}
	search.visited[directory] = true
	entries := read_directory(directory)
	slice.sort_by(entries, proc(a, b: os.File_Info) -> bool {
		return a.name < b.name
	})
	for entry in entries {
		if strings.has_suffix(entry.name, ".odin") && !strings.has_prefix(entry.name, ".") && type_of_entry(directory, entry) == .Regular {
			allocator := search.packages.allocator
			append(&search.packages, Package{strings.clone(name, allocator), strings.clone(directory, allocator)})
			break
		}
	}
	for entry in entries {
		if strings.has_prefix(entry.name, ".") || type_of_entry(directory, entry) != .Directory {
			continue
		}
		inner_name := entry.name if name == "" else strings.concatenate({name, "/", entry.name}, context.temp_allocator)
		collect_packages(search, path_of_entry(directory, entry, context.temp_allocator), inner_name)
	}
}

@(private = "file")
type_of_entry :: proc(directory: string, entry: os.File_Info) -> os.File_Type {
	if entry.type != .Symlink {
		return entry.type
	}
	followed, error := os.stat(join(directory, entry.name, context.temp_allocator), context.temp_allocator)
	return .Undetermined if error != nil else followed.type
}

@(private = "file")
path_of_entry :: proc(directory: string, entry: os.File_Info, allocator := context.allocator) -> string {
	path := join(directory, entry.name, allocator)
	return canonical_path(path, allocator) if entry.type == .Symlink else path
}

@(private = "file")
read_directory :: proc(directory: string) -> []os.File_Info {
	entries, _ := os.read_all_directory_by_path(directory, context.temp_allocator)
	return entries
}
