#+build !darwin
#+build !linux
#+build !freebsd
#+build !openbsd
#+build !netbsd
package server

import "core:io"
import "core:os"

@(private)
end_on_signals :: proc() {}

@(private)
input_until_signalled :: proc() -> io.Reader {
	return os.to_reader(os.stdin)
}
