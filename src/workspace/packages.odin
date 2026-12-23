package workspace

import "core:os"
import "core:slice"
import "core:strings"

list_package_files :: proc(directory: string, target: Target, allocator := context.allocator) -> []string {
	files := make([dynamic]string, allocator)
	for entry in read_directory(directory) {
		if entry.type == .Regular && is_package_file(entry.name, target) {
			append(&files, join(directory, entry.name, allocator))
		}
	}
	slice.sort(files[:])
	return files[:]
}

list_packages :: proc(root: string, allocator := context.allocator) -> []string {
	directories := make([dynamic]string, allocator)
	collect_packages(root, &directories, allocator)
	slice.sort(directories[:])
	return directories[:]
}

@(private = "file")
collect_packages :: proc(directory: string, directories: ^[dynamic]string, allocator := context.allocator) {
	has_code: bool
	for entry in read_directory(directory) {
		if strings.has_prefix(entry.name, ".") {
			continue
		}
		#partial switch entry.type {
		case .Directory:
			collect_packages(join(directory, entry.name, context.temp_allocator), directories, allocator)
		case .Regular:
			has_code ||= strings.has_suffix(entry.name, ".odin")
		}
	}
	if has_code {
		append(directories, strings.clone(directory, allocator))
	}
}

@(private = "file")
read_directory :: proc(directory: string) -> []os.File_Info {
	entries, _ := os.read_all_directory_by_path(directory, context.temp_allocator)
	return entries
}
