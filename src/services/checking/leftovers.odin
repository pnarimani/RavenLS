package checking

import "core:os"
import "core:strconv"
import "core:strings"

@(private)
DIRECTORY_PREFIX :: "ravenls-"

remove_leftovers :: proc(parent := "") {
	directory := parent
	if directory == "" {
		directory, _ = os.temp_directory(context.temp_allocator)
	}
	entries, _ := os.read_all_directory_by_path(directory, context.temp_allocator)
	for entry in entries {
		pid := creator_of(entry.name) or_continue
		if entry.type == .Directory && is_process_gone(pid) && is_own_directory(entry.fullpath) {
			_ = os.remove_all(entry.fullpath)
		}
	}
}

@(private = "file")
creator_of :: proc(name: string) -> (pid: int, ok: bool) {
	if !strings.has_prefix(name, DIRECTORY_PREFIX) {
		return
	}
	digits, dash, _ := strings.partition(name[len(DIRECTORY_PREFIX):], "-")
	pid, ok = strconv.parse_int(digits, 10)
	return pid, ok && dash != "" && pid > 0
}
