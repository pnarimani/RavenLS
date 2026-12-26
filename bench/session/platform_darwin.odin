package session

import "core:os"
import "core:sys/darwin"
import "core:sys/posix"

foreign import system "system:System"

@(private = "file")
foreign system {
	mach_host_self :: proc "c" () -> u32 ---
	host_statistics :: proc "c" (host: u32, flavor: i32, info: rawptr, count: ^u32) -> i32 ---
}

@(private = "file")
Ticks :: struct {
	user, system, idle, nice: u32,
}

@(private = "file")
PROCESSOR_LOAD :: 3

processor_ticks :: proc() -> (busy, all: int) {
	ticks: Ticks
	count := u32(size_of(Ticks) / size_of(u32))
	if host_statistics(mach_host_self(), PROCESSOR_LOAD, &ticks, &count) != 0 {
		return
	}
	busy = int(ticks.user) + int(ticks.system) + int(ticks.nice)
	return busy, busy + int(ticks.idle)
}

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
