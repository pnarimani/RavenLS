#+build windows
package testkit

import "core:os"
import "core:sys/windows"

Unreadable_File :: struct {
	handle: windows.HANDLE,
}

make_writable :: proc(path: string) -> os.Error {
	if !windows.SetFileAttributesW(windows.utf8_to_wstring(path), windows.FILE_ATTRIBUTE_NORMAL) {
		return os.Platform_Error(windows.GetLastError())
	}
	return nil
}

make_unreadable :: proc(path: string) -> (lock: Unreadable_File, err: os.Error) {
	handle := windows.CreateFileW(windows.utf8_to_wstring(path), windows.GENERIC_READ, 0, nil, windows.OPEN_EXISTING, windows.FILE_ATTRIBUTE_NORMAL, nil)
	if handle == windows.INVALID_HANDLE_VALUE {
		return {}, os.Platform_Error(windows.GetLastError())
	}
	whole_file: windows.OVERLAPPED
	if !windows.LockFileEx(handle, windows.LOCKFILE_EXCLUSIVE_LOCK, 0, max(u32), max(u32), &whole_file) {
		error := os.Platform_Error(windows.GetLastError())
		windows.CloseHandle(handle)
		return {}, error
	}
	return {handle = handle}, nil
}

make_readable :: proc(lock: Unreadable_File) -> os.Error {
	if !windows.CloseHandle(lock.handle) {
		return os.Platform_Error(windows.GetLastError())
	}
	return nil
}
