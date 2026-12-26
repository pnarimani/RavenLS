package session

import "core:os"
import "core:sys/windows"

most_memory_of :: proc(process: os.Process) -> int {
	counters: windows.PROCESS_MEMORY_COUNTERS
	counters.cb = size_of(counters)
	if !windows.GetProcessMemoryInfo(windows.HANDLE(process.handle), &counters, size_of(counters)) {
		return 0
	}
	return int(counters.PeakWorkingSetSize)
}

keep_private :: proc(file: ^os.File) {
	_ = windows.SetHandleInformation(transmute(windows.HANDLE)os.fd(file), windows.HANDLE_FLAG_INHERIT, 0)
}
