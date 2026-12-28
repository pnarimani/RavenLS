package workspace

import "../arenas"
import "../syntax"
import "../trace"
import "core:os"
import "core:time"

Stamp :: struct {
	size:        i64,
	seconds:     i64,
	nanoseconds: i64,
	inode:       u64,
}

@(private)
RACY_STAMP_NANOS :: 100_000_000

Root_Alias :: struct {
	given:     string,
	canonical: string,
}

read_clock :: proc() -> i64 {
	return time.time_to_unix_nano(time.now())
}

is_racy :: proc(stamp: Stamp, read_at: i64) -> bool {
	return abs(read_at - (stamp.seconds * 1_000_000_000 + stamp.nanoseconds)) <= RACY_STAMP_NANOS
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

canonical_path_of_change :: proc(directories: ^map[string]string, path: string, allocator := context.allocator) -> string {
	directory, name := os.split_path(path)
	if is_link(path) || directory == "" || name == "" || name == "." || name == ".." {
		return canonical_path(path, allocator)
	}
	resolved, is_known := directories[directory]
	if !is_known {
		resolved = canonical_path(directory, directories.allocator)
		directories[directory] = resolved
	}
	joined, _ := os.join_path({resolved, name}, allocator)
	return joined
}

read_from_disk :: proc(pool: ^arenas.Pool, path, uri: string) -> ^syntax.File {
	trace.zone("workspace: read from disk", path)
	trace.count(.Reads)
	handle, open_error := open_for_reading(path)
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
