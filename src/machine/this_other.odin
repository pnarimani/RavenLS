#+build !darwin
#+build !linux
#+build !windows
package machine

@(private)
read_this :: proc(data: rawptr) -> Reading {
	return {}
}
