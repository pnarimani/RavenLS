package machine

import "core:os"
import "core:strconv"
import "core:strings"

Memory :: struct {
	total, available: int,
}

@(private = "file")
LOW :: 2 << 30
@(private = "file")
CRITICAL :: 512 << 20

pressure_of :: proc(memory: Memory) -> Pressure {
	switch {
	case memory.total <= 0:
		return .Unknown
	case memory.available < min(memory.total / 16, CRITICAL):
		return .Critical
	case memory.available < min(memory.total / 8, LOW):
		return .Low
	}
	return .Plenty
}

parse_memory_report :: proc(report: string) -> Memory {
	total, has_total := number_after(report, "MemTotal:")
	available, has_available := number_after(report, "MemAvailable:")
	return {total << 10, available << 10} if has_total && has_available else {}
}

within_containers :: proc(computer: Memory, root, membership: string) -> Memory {
	memory := computer
	rest := membership
	for line in strings.split_lines_iterator(&rest) {
		if !strings.has_prefix(line, "0::/") {
			continue
		}
		path := strings.trim_suffix(line[len("0::"):], "/")
		for {
			if limited, is_limited := container_memory(strings.concatenate({root, path}, context.temp_allocator)); is_limited {
				memory.total = min(memory.total, limited.total)
				memory.available = min(memory.available, limited.available)
			}
			if path == "" {
				break
			}
			path = path[:strings.last_index_byte(path, '/')]
		}
	}
	return memory
}

@(private = "file")
container_memory :: proc(directory: string) -> (memory: Memory, ok: bool) {
	limit := strconv.parse_int(read_text(directory, "memory.max"), 10) or_return
	used := strconv.parse_int(read_text(directory, "memory.current"), 10) or_return
	usage := read_text(directory, "memory.stat")
	idle_files, _ := number_after(usage, "inactive_file ")
	active_files, _ := number_after(usage, "active_file ")
	return {limit, max(0, limit - used + idle_files + active_files / 2)}, true
}

@(private = "file")
number_after :: proc(report, name: string) -> (number: int, ok: bool) {
	rest := report
	for line in strings.split_lines_iterator(&rest) {
		if strings.has_prefix(line, name) {
			digits := strings.trim_suffix(strings.trim_space(line[len(name):]), " kB")
			return strconv.parse_int(digits, 10)
		}
	}
	return
}

@(private)
read_text :: proc(directory, name: string) -> string {
	content, error := os.read_entire_file(strings.concatenate({directory, "/", name}, context.temp_allocator), context.temp_allocator)
	return strings.trim_space(string(content)) if error == nil else ""
}
