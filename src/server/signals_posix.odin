#+build darwin, linux, freebsd, openbsd, netbsd
package server

import "../threads"
import "core:c"
import "core:io"
import "core:os"
import "core:sys/posix"

@(private = "file")
wake_up: [2]posix.FD

@(private)
end_on_signals :: proc() {
	error := posix.pipe(&wake_up)
	assert(error == .OK, "could not create a pipe")
	for end in wake_up {
		posix.fcntl(end, .SETFD, i32(posix.FD_CLOEXEC))
	}
	ending := posix.sigaction_t {
		sa_handler = request_end,
		sa_flags   = {.RESETHAND, .RESTART},
	}
	posix.sigemptyset(&ending.sa_mask)
	for signal in ([]posix.Signal{.SIGTERM, .SIGHUP, .SIGINT}) {
		posix.sigaction(signal, &ending, nil)
	}
	ignoring := posix.sigaction_t {
		sa_handler = auto_cast posix.SIG_IGN,
	}
	posix.sigemptyset(&ignoring.sa_mask)
	posix.sigaction(.SIGPIPE, &ignoring, nil)
}

@(private = "file")
request_end :: proc "c" (signal: posix.Signal) {
	before := posix.errno()
	end_input()
	posix.errno(before)
}

@(private = "file")
end_input :: proc "c" () {
	signalled := [1]byte{1}
	posix.write(wake_up[1], raw_data(signalled[:]), 1)
}

@(private)
standard_input :: proc() -> Input {
	return {reader = {data = nil, procedure = read_until_signalled}, wake = proc(data: rawptr, reading: ^threads.Thread) {
		end_input()
	}}
}

@(private = "file")
read_until_signalled :: proc(data: rawptr, mode: io.Stream_Mode, p: []byte, offset: i64, whence: io.Seek_From) -> (count: i64, error: io.Error) {
	if mode != .Read {
		return 0, .Unsupported
	}
	waiting := [2]posix.pollfd{{fd = posix.STDIN_FILENO, events = {.IN}}, {fd = wake_up[0], events = {.IN}}}
	for posix.poll(&waiting[0], len(waiting), c.int(-1)) < 0 {
		if posix.errno() != .EINTR {
			return 0, .Unknown
		}
	}
	if waiting[1].revents != {} {
		return 0, .EOF
	}
	length: int
	length, error = io.read(os.to_reader(os.stdin), p)
	return i64(length), error
}
