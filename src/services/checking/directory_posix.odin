#+build darwin, linux, freebsd, openbsd, netbsd
package checking

import "core:strings"
import "core:sys/posix"

@(private)
is_process_gone :: proc(pid: int) -> bool {
	return posix.kill(posix.pid_t(pid), .NONE) != .OK && posix.errno() == .ESRCH
}

@(private)
is_own_directory :: proc(path: string) -> bool {
	status: posix.stat_t
	name := strings.clone_to_cstring(path, context.temp_allocator)
	return posix.lstat(name, &status) == .OK && posix.S_ISDIR(status.st_mode) && status.st_uid == posix.getuid()
}
