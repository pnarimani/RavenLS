package session

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

most_memory_of :: proc(process: os.Process) -> int {
	content, _ := os.read_entire_file(fmt.tprintf("/proc/%d/status", process.pid), context.temp_allocator)
	rest := string(content)
	for line in strings.split_lines_iterator(&rest) {
		if strings.has_prefix(line, "VmHWM:") {
			kilobytes, _ := strconv.parse_int(strings.trim_suffix(strings.trim_space(line[len("VmHWM:"):]), " kB"), 10)
			return kilobytes << 10
		}
	}
	return 0
}

keep_private :: proc(file: ^os.File) {}
