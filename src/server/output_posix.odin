#+build darwin, linux, freebsd, openbsd, netbsd
package server

import "core:c"
import "core:sys/posix"

@(private)
write_to_standard_output :: proc(header, body: string) -> bool {
	left := [2]string{header, body}
	for len(left[1]) > 0 {
		parts: [2]posix.iovec
		for part, i in left {
			parts[i] = {raw_data(part), c.size_t(len(part))}
		}
		written := int(posix.writev(posix.STDOUT_FILENO, raw_data(parts[:]), len(parts)))
		if written < 0 {
			if posix.errno() == .EINTR {
				continue
			}
			return false
		}
		from_header := min(written, len(left[0]))
		left[0] = left[0][from_header:]
		left[1] = left[1][written - from_header:]
	}
	return true
}
