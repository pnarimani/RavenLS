package workspace

import "../cancellation"
import "../trace"
import "core:os"
import "core:slice"
import "core:strings"

Package :: struct {
	name:      string,
	directory: string,
}

Package_File :: struct {
	path: string,
	size: int,
}

Surveyed_Package :: struct {
	using contents: Package,
	files:          []Package_File,
}

list_package_files :: proc(directory: string, target: Target, allocator := context.allocator) -> []string {
	files := make([dynamic]string, allocator)
	canonical_directory := canonical_path(directory, context.temp_allocator)
	listed, _ := read_directory(canonical_directory)
	for entry in listed {
		if is_package_file(entry.name, target) && is_file_entry(canonical_directory, entry) {
			append(&files, path_of_entry(canonical_directory, entry, allocator))
		}
	}
	slice.sort(files[:])
	return slice.unique(files[:])
}

list_packages :: proc(root: string, stop: ^cancellation.Token = nil, allocator := context.allocator) -> []Package {
	surveyed := survey_packages(root, stop, context.temp_allocator)
	packages := make([]Package, len(surveyed), allocator)
	for found, i in surveyed {
		packages[i] = {strings.clone(found.name, allocator), strings.clone(found.directory, allocator)}
	}
	return packages
}

survey_packages :: proc(root: string, stop: ^cancellation.Token = nil, allocator := context.allocator, excluded: []string = nil) -> []Surveyed_Package {
	trace.zone("workspace: survey packages", root)
	search := Package_Search {
		stop     = stop,
		excluded = excluded,
		packages = make([dynamic]Surveyed_Package, allocator),
		visited  = make(map[string]bool, context.temp_allocator),
	}
	collect_packages(&search, canonical_path(root, context.temp_allocator), "")
	return search.packages[:]
}

@(private = "file")
Package_Search :: struct {
	stop:     ^cancellation.Token,
	excluded: []string,
	packages: [dynamic]Surveyed_Package,
	visited:  map[string]bool,
}

@(private = "file")
collect_packages :: proc(search: ^Package_Search, directory, name: string) {
	if directory in search.visited || search.stop != nil && cancellation.is_cancelled(search.stop) {
		return
	}
	search.visited[directory] = true
	entries, _ := read_directory(directory)
	slice.sort_by(entries, proc(a, b: os.File_Info) -> bool {
		return a.name < b.name
	})
	allocator := search.packages.allocator
	files := make([dynamic]Package_File, allocator)
	for entry in entries {
		if strings.has_suffix(entry.name, ".odin") && !strings.has_prefix(entry.name, ".") && is_file_entry(directory, entry) {
			append(&files, Package_File{path_of_entry(directory, entry, allocator), int(entry.size)})
		}
	}
	if len(files) > 0 {
		append(&search.packages, Surveyed_Package{{strings.clone(name, allocator), strings.clone(directory, allocator)}, files[:]})
	}
	for entry in entries {
		if strings.has_prefix(entry.name, ".") || type_of_entry(directory, entry) != .Directory {
			continue
		}
		path := path_of_entry(directory, entry, context.temp_allocator)
		if is_excluded_folder(search.excluded, entry.name, path) {
			continue
		}
		inner_name := entry.name if name == "" else strings.concatenate({name, "/", entry.name}, context.temp_allocator)
		collect_packages(search, path, inner_name)
	}
}

Listed_File :: struct {
	path:  string,
	stamp: Stamp,
}

list_directory :: proc(directory: string, excluded: []string, allocator := context.allocator) -> (files: []Listed_File, folders: []string, exists: bool) {
	entries, is_read := read_directory(directory)
	found := make([dynamic]Listed_File, allocator)
	inner := make([dynamic]string, allocator)
	for entry in entries {
		if strings.has_prefix(entry.name, ".") {
			continue
		}
		#partial switch type_of_entry(directory, entry) {
		case .Directory:
			path := path_of_entry(directory, entry, allocator)
			if !is_excluded_folder(excluded, entry.name, path) {
				append(&inner, path)
			}
			continue
		}
		if strings.has_suffix(entry.name, ".odin") && is_file_entry(directory, entry) {
			path := path_of_entry(directory, entry, allocator)
			stamp := stamp_of_entry(path, entry) or_continue
			append(&found, Listed_File{path, stamp})
		}
	}
	slice.sort_by(found[:], proc(a, b: Listed_File) -> bool {
		return a.path < b.path
	})
	slice.sort(inner[:])
	unique := slice.unique_proc(found[:], proc(a, b: Listed_File) -> bool {
		return a.path == b.path
	})
	return unique, slice.unique(inner[:]), is_read
}

@(private)
type_of_entry :: proc(directory: string, entry: os.File_Info) -> os.File_Type {
	if entry.type != .Symlink {
		return entry.type
	}
	trace.count(.Stats)
	followed, error := os.stat(join(directory, entry.name, context.temp_allocator), context.temp_allocator)
	return .Undetermined if error != nil else followed.type
}

@(private)
is_file_entry :: proc(directory: string, entry: os.File_Info) -> bool {
	#partial switch type_of_entry(directory, entry) {
	case .Regular:
		return true
	case .Undetermined:
		return entry.type != .Symlink
	}
	return false
}

@(private)
path_of_entry :: proc(directory: string, entry: os.File_Info, allocator := context.allocator) -> string {
	path := join(directory, entry.name, allocator)
	return canonical_path(path, allocator) if entry.type == .Symlink else path
}

@(private)
read_directory :: proc(directory: string) -> (entries: []os.File_Info, is_read: bool) {
	trace.count(.Lists)
	found, error := os.read_all_directory_by_path(directory, context.temp_allocator)
	return found, error == nil
}
