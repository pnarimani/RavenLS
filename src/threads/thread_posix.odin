#+build darwin, linux, freebsd, openbsd, netbsd
package threads

import "base:runtime"
import "core:sync"
import "core:sys/posix"

STACK_SIZE :: 8 << 20

Thread :: struct {
	handle:    posix.pthread_t,
	data:      rawptr,
	run:       proc(data: rawptr),
	is_done:   bool,
	is_joined: bool,
	allocator: runtime.Allocator,
}

start :: proc(data: ^$T, run: proc(data: ^T), allocator := context.allocator) -> ^Thread {
	return start_raw(data, auto_cast run, allocator)
}

is_done :: proc(thread: ^Thread) -> bool {
	return sync.atomic_load(&thread.is_done)
}

join :: proc(thread: ^Thread) {
	if !thread.is_joined {
		posix.pthread_join(thread.handle, nil)
		thread.is_joined = true
	}
}

destroy :: proc(thread: ^Thread) {
	join(thread)
	free(thread, thread.allocator)
}

@(private)
start_raw :: proc(data: rawptr, run: proc(data: rawptr), allocator: runtime.Allocator) -> ^Thread {
	thread := new(Thread, allocator)
	thread.data = data
	thread.run = run
	thread.allocator = allocator

	attributes: posix.pthread_attr_t
	posix.pthread_attr_init(&attributes)
	defer posix.pthread_attr_destroy(&attributes)
	posix.pthread_attr_setstacksize(&attributes, STACK_SIZE)
	error := posix.pthread_create(&thread.handle, &attributes, enter, thread)
	assert(error == nil, "could not start a thread")
	return thread
}

@(private = "file")
enter :: proc "c" (data: rawptr) -> rawptr {
	context = runtime.default_context()
	thread := (^Thread)(data)
	thread.run(thread.data)
	runtime.default_temp_allocator_destroy(&runtime.global_default_temp_allocator_data)
	runtime.run_thread_local_cleaners()
	sync.atomic_store(&thread.is_done, true)
	return nil
}
