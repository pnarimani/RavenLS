#+build windows
package testkit

import "core:os"
import "core:sys/windows"

Unreadable_File :: struct {
	handle: windows.HANDLE,
}

make_unreadable :: proc(path: string) -> (lock: Unreadable_File, err: os.Error) {
	handle := windows.CreateFileW(windows.utf8_to_wstring(path), windows.GENERIC_READ, 0, nil, windows.OPEN_EXISTING, windows.FILE_ATTRIBUTE_NORMAL, nil)
	if handle == windows.INVALID_HANDLE_VALUE {
		return {}, os.Platform_Error(windows.GetLastError())
	}
	return {handle = handle}, nil
}

make_readable :: proc(lock: Unreadable_File) -> os.Error {
	if !windows.CloseHandle(lock.handle) {
		return os.Platform_Error(windows.GetLastError())
	}
	return nil
}
