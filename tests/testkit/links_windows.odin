#+build windows
package testkit

import "core:os"
import "core:strings"
import "core:sys/windows"

create_link :: proc(target, link: string) -> os.Error {
	resolved := target
	if !os.is_absolute_path(target) {
		resolved, _ = os.join_path({os.dir(link), target}, context.temp_allocator)
	}
	flags := windows.SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE
	if os.is_directory(resolved) {
		flags |= windows.SYMBOLIC_LINK_FLAG_DIRECTORY
	}
	stored, _ := strings.replace_all(target, "/", `\`, context.temp_allocator)
	if windows.CreateSymbolicLinkW(windows.utf8_to_wstring(link), windows.utf8_to_wstring(stored), flags) == windows.BOOLEAN(false) {
		return os.Platform_Error(windows.GetLastError())
	}
	return nil
}
