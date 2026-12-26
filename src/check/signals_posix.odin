#+build darwin, linux, freebsd, openbsd, netbsd
package check

import "base:runtime"
import "core:sync"
import "core:sys/posix"

@(private = "file")
interrupted: ^Interruption
@(private = "file")
received: posix.Signal

stop_on_signals :: proc(interruption: ^Interruption) {
	interrupted = interruption
	stopping := posix.sigaction_t {
		sa_handler = stop,
		sa_flags   = {.RESETHAND, .RESTART},
	}
	posix.sigemptyset(&stopping.sa_mask)
	for signal in ([]posix.Signal{.SIGTERM, .SIGHUP, .SIGINT}) {
		before: posix.sigaction_t
		posix.sigaction(signal, nil, &before)
		if before.sa_handler != auto_cast posix.SIG_IGN {
			posix.sigaction(signal, &stopping, nil)
		}
	}
}

end_with_signal :: proc() {
	if signal := sync.atomic_load(&received); signal != posix.Signal(0) {
		posix.raise(signal)
	}
}

@(private = "file")
stop :: proc "c" (signal: posix.Signal) {
	context = runtime.default_context()
	sync.atomic_store(&received, signal)
	interrupt(interrupted)
}
