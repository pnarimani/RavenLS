#+build windows
package testkit

import "core:fmt"
import "core:sync"
import "core:sys/windows"

@(private = "file")
DDD_REMOVE_DEFINITION :: 2

foreign import kernel32 "system:Kernel32.lib"

@(default_calling_convention = "system", private = "file")
foreign kernel32 {
	GetLogicalDrives :: proc() -> windows.DWORD ---
	DefineDosDeviceW :: proc(flags: windows.DWORD, name, target: windows.wstring) -> windows.BOOL ---
}

@(private = "file")
mapping: sync.Mutex

unused_drive :: proc(after := 'C') -> string {
	sync.guard(&mapping)
	taken := GetLogicalDrives()
	for letter in after + 1 ..= 'Z' {
		if taken & (1 << u32(letter - 'A')) == 0 {
			return fmt.aprintf("%c:\\", letter)
		}
	}
	return ""
}

map_drive :: proc(directory: string) -> (root: string, ok: bool) {
	sync.guard(&mapping)
	taken := GetLogicalDrives()
	for letter := 'Z'; letter > 'C'; letter -= 1 {
		if taken & (1 << u32(letter - 'A')) != 0 {
			continue
		}
		name := fmt.tprintf("%c:", letter)
		if DefineDosDeviceW(0, windows.utf8_to_wstring(name), windows.utf8_to_wstring(directory)) {
			return fmt.aprintf("%s\\", name), true
		}
	}
	return "", false
}

unmap_drive :: proc(root: string) {
	sync.guard(&mapping)
	DefineDosDeviceW(DDD_REMOVE_DEFINITION, windows.utf8_to_wstring(root[:2]), nil)
}
