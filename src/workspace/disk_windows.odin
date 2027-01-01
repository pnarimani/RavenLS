package workspace

import "base:runtime"
import "../trace"
import "core:os"
import "core:strings"
import "core:sys/windows"
import "core:time"

stamp_of :: proc(path: string) -> (stamp: Stamp, ok: bool) {
	trace.count(.Stats)
	info, error := os.stat(path, context.temp_allocator)
	if error != nil {
		return
	}
	nanos := time.time_to_unix_nano(info.modification_time)
	return {info.size, nanos / 1_000_000_000, nanos % 1_000_000_000, u64(info.inode)}, true
}

@(private)
stamp_of_entry :: proc(path: string, _: os.File_Info) -> (stamp: Stamp, ok: bool) {
	return stamp_of(path)
}

is_folder :: proc(path: string) -> bool {
	return os.is_directory(path)
}

open_folder_for_changes :: proc(directory: string) -> windows.HANDLE {
	return windows.CreateFileW(long_path(directory), windows.FILE_LIST_DIRECTORY, windows.FILE_SHARE_READ | windows.FILE_SHARE_WRITE | windows.FILE_SHARE_DELETE, nil, windows.OPEN_EXISTING, windows.FILE_FLAG_BACKUP_SEMANTICS | windows.FILE_FLAG_OVERLAPPED, nil)
}

@(private)
resolve_links :: proc(path: string, allocator := context.allocator) -> (resolved: string, ok: bool) {
	handle := windows.CreateFileW(long_path(path), 0, windows.FILE_SHARE_READ | windows.FILE_SHARE_WRITE | windows.FILE_SHARE_DELETE, nil, windows.OPEN_EXISTING, windows.FILE_FLAG_BACKUP_SEMANTICS, nil)
	if handle == windows.INVALID_HANDLE_VALUE {
		return
	}
	defer windows.CloseHandle(handle)
	buffer := make([]u16, windows.MAX_PATH, context.temp_allocator)
	for {
		length := windows.GetFinalPathNameByHandleW(handle, cstring16(raw_data(buffer)), windows.DWORD(len(buffer)), windows.VOLUME_NAME_DOS)
		if length == 0 {
			return
		}
		if int(length) < len(buffer) {
			text, error := windows.utf16_to_utf8(buffer[:length], context.temp_allocator)
			if error != nil {
				return
			}
			return without_device_prefix(text, allocator), true
		}
		buffer = make([]u16, int(length) + 1, context.temp_allocator)
	}
}

@(private = "file")
long_path :: proc(path: string) -> windows.wstring {
	if len(path) < windows.MAX_PATH || strings.has_prefix(path, `\\?\`) || !os.is_absolute_path(path) {
		return windows.utf8_to_wstring(path)
	}
	if strings.has_prefix(path, `\\`) {
		return windows.utf8_to_wstring(strings.concatenate({`\\?\UNC\`, path[2:]}, context.temp_allocator))
	}
	return windows.utf8_to_wstring(strings.concatenate({`\\?\`, path}, context.temp_allocator))
}

@(private = "file")
without_device_prefix :: proc(text: string, allocator: runtime.Allocator) -> string {
	if strings.has_prefix(text, `\\?\UNC\`) {
		share := text[len(`\\?\UNC\`):]
		is_root := strings.count(share, `\`) == 1
		return strings.concatenate({`\\`, share, `\` if is_root else ""}, allocator)
	}
	return strings.clone(strings.trim_prefix(text, `\\?\`), allocator)
}

@(private)
is_link :: proc(path: string) -> bool {
	info, error := os.lstat(path, context.temp_allocator)
	return error == nil && info.type == .Symlink
}

@(private)
is_read_only :: proc(path: string, _: os.File_Info) -> bool {
	attributes := windows.GetFileAttributesW(long_path(path))
	return attributes != windows.INVALID_FILE_ATTRIBUTES && attributes & windows.FILE_ATTRIBUTE_READONLY != 0
}

open_for_reading :: proc(path: string) -> (^os.File, os.Error) {
	handle := windows.CreateFileW(long_path(path), windows.GENERIC_READ, windows.FILE_SHARE_READ | windows.FILE_SHARE_WRITE | windows.FILE_SHARE_DELETE, nil, windows.OPEN_EXISTING, windows.FILE_ATTRIBUTE_NORMAL, nil)
	if handle == windows.INVALID_HANDLE_VALUE {
		return nil, os.Platform_Error(windows.GetLastError())
	}
	return os.new_file(uintptr(handle), path), nil
}
