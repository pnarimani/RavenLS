#+build linux, darwin, freebsd, openbsd, netbsd
#+private
package testkit

import "core:sys/posix"

ignore_broken_pipes :: proc() {
	posix.signal(.SIGPIPE, auto_cast posix.SIG_IGN)
}
