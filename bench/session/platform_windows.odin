package session

import "core:os"
import "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"

@(private = "file")
foreign kernel32 {
	GetSystemTimes :: proc "system" (idle, kernel, user: ^windows.FILETIME) -> windows.BOOL ---
}

most_memory_of :: proc(process: os.Process) -> int {
	counters: windows.PROCESS_MEMORY_COUNTERS
	counters.cb = size_of(counters)
	if !windows.GetProcessMemoryInfo(windows.HANDLE(process.handle), &counters, size_of(counters)) {
		return 0
	}
	return int(counters.PeakWorkingSetSize)
}

processor_ticks :: proc() -> (busy, all: int) {
	idle, kernel, user: windows.FILETIME
	if !GetSystemTimes(&idle, &kernel, &user) {
		return
	}
	all = int(transmute(u64)kernel) + int(transmute(u64)user)
	return all - int(transmute(u64)idle), all
}

keep_private :: proc(file: ^os.File) {
	_ = windows.SetHandleInformation(transmute(windows.HANDLE)os.fd(file), windows.HANDLE_FLAG_INHERIT, 0)
}
