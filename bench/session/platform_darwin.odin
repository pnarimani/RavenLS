package session

import "core:os"
import "core:sys/darwin"
import "core:sys/posix"

@(private = "file")
Usage :: struct {
	using first:      darwin.rusage_info_v0,
	children:         [6]u64,
	disk:             [2]u64,
	processor:        [7]u64,
	system:           [2]u64,
	logical_writes:   u64,
	most_footprint:   u64,
	rest:             [6]u64,
}

most_memory_of :: proc(process: os.Process) -> int {
	usage: Usage
	if darwin.proc_pid_rusage(posix.pid_t(process.pid), .V4, &usage) != 0 {
		return 0
	}
	return int(usage.most_footprint)
}

keep_private :: proc(file: ^os.File) {}
