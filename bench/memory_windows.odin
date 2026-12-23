package bench

import "core:sys/windows"

peak_memory :: proc() -> int {
	counters: windows.PROCESS_MEMORY_COUNTERS
	windows.GetProcessMemoryInfo(windows.GetCurrentProcess(), &counters, size_of(counters))
	return int(counters.PeakWorkingSetSize)
}
