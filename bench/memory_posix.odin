#+build darwin, linux, freebsd, openbsd, netbsd
package bench

import "core:sys/posix"

peak_memory :: proc() -> int {
	usage: posix.rusage
	posix.getrusage(.SELF, &usage)
	return int(usage.ru_maxrss) when ODIN_OS == .Darwin else int(usage.ru_maxrss) << 10
}
