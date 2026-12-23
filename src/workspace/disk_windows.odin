package workspace

import "core:os"
import "core:time"

stamp_of :: proc(path: string) -> (stamp: Stamp, ok: bool) {
	info, error := os.stat(path, context.temp_allocator)
	if error != nil {
		return
	}
	return {info.size, time.time_to_unix_nano(info.modification_time), 0, u64(info.inode)}, true
}

@(private)
resolve_links :: proc(path: string, allocator := context.allocator) -> (resolved: string, ok: bool) {
	info, error := os.stat(path, context.temp_allocator)
	if error != nil {
		return
	}
	cleaned, _ := os.clean_path(info.fullpath, allocator)
	return cleaned, true
}

@(private)
is_link :: proc(path: string) -> bool {
	return true
}
