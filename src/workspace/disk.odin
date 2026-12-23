package workspace

import "../arenas"
import "../syntax"
import "core:os"

Stamp :: struct {
	size:        i64,
	seconds:     i64,
	nanoseconds: i64,
	inode:       u64,
}

canonical_path :: proc(path: string, allocator := context.allocator) -> string {
	if resolved, exists := resolve_links(path, allocator); exists {
		return resolved
	}
	directory, name := os.split_path(path)
	if name == "" || directory == "" || directory == path {
		cleaned, _ := os.clean_path(path, allocator)
		return cleaned
	}
	joined, _ := os.join_path({canonical_path(directory, context.temp_allocator), name}, allocator)
	return joined
}

@(private)
read_from_disk :: proc(pool: ^arenas.Pool, path, uri: string) -> ^syntax.File {
	handle, open_error := os.open(path)
	if open_error != nil {
		return nil
	}
	defer os.close(handle)
	size, size_error := os.file_size(handle)
	if size_error != nil {
		return nil
	}
	file, code := syntax.begin_file(pool, path, int(size), uri)
	count, read_error := os.read_full(handle, code)
	if read_error != nil && read_error != .Unexpected_EOF && read_error != .EOF {
		syntax.release(file)
		return nil
	}
	syntax.finish_file(file, count)
	return file
}
