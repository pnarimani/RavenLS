package checking

import "core:os"
import "core:sys/windows"

@(private = "file")
STILL_ACTIVE :: 259

@(private)
is_process_gone :: proc(pid: int) -> bool {
	process := windows.OpenProcess(windows.PROCESS_QUERY_LIMITED_INFORMATION, false, windows.DWORD(pid))
	if process == nil {
		return windows.GetLastError() == windows.ERROR_INVALID_PARAMETER
	}
	defer windows.CloseHandle(process)
	exit_code: windows.DWORD
	return bool(windows.GetExitCodeProcess(process, &exit_code)) && exit_code != STILL_ACTIVE
}

@(private)
is_own_directory :: proc(path: string) -> bool {
	return os.is_directory(path)
}
