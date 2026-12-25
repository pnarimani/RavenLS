#+build !darwin
#+build !linux
#+build !freebsd
#+build !openbsd
#+build !netbsd
package check

stop_on_signals :: proc(interruption: ^Interruption) {}

end_with_signal :: proc() {}
