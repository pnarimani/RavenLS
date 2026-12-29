#+build darwin, linux, freebsd, openbsd, netbsd
package workspace

import "../trace"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:time"

stamp_of :: proc(path: string) -> (stamp: Stamp, ok: bool) {
	trace.count(.Stats)
	buffer: [posix.PATH_MAX]byte
	if len(path) >= len(buffer) {
		return
	}
	copy(buffer[:], path)
	status: posix.stat_t
	if posix.stat(cstring(&buffer[0]), &status) != .OK {
		return
	}
	return {i64(status.st_size), i64(status.st_mtim.tv_sec), i64(status.st_mtim.tv_nsec), u64(status.st_ino)}, true
}

@(private)
stamp_of_entry :: proc(path: string, entry: os.File_Info) -> (stamp: Stamp, ok: bool) {
	if entry.type != .Regular {
		return stamp_of(path)
	}
	nanos := time.time_to_unix_nano(entry.modification_time)
	seconds, nanoseconds := nanos / 1_000_000_000, nanos % 1_000_000_000
	if nanoseconds < 0 {
		seconds, nanoseconds = seconds - 1, nanoseconds + 1_000_000_000
	}
	return {entry.size, seconds, nanoseconds, u64(entry.inode)}, true
}

is_folder :: proc(path: string) -> bool {
	status: posix.stat_t
	name := strings.clone_to_cstring(path, context.temp_allocator)
	return posix.stat(name, &status) == .OK && posix.S_ISDIR(status.st_mode)
}

@(private)
resolve_links :: proc(path: string, allocator := context.allocator) -> (resolved: string, ok: bool) {
	trace.count(.Stats)
	buffer: [posix.PATH_MAX]byte
	name := strings.clone_to_cstring(path, context.temp_allocator)
	if posix.realpath(name, &buffer[0]) == nil {
		return
	}
	return strings.clone(string(cstring(&buffer[0])), allocator), true
}

@(private)
is_link :: proc(path: string) -> bool {
	trace.count(.Stats)
	status: posix.stat_t
	name := strings.clone_to_cstring(path, context.temp_allocator)
	return posix.lstat(name, &status) == .OK && posix.S_ISLNK(status.st_mode)
}

@(private)
is_read_only :: proc(_: string, info: os.File_Info) -> bool {
	return .Write_User not_in info.mode
}

open_for_reading :: proc(path: string) -> (^os.File, os.Error) {
	return os.open(path)
}
