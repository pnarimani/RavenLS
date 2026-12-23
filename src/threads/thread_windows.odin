package threads

import "core:thread"

@(require, extra_linker_flags = "/STACK:8388608")
foreign import kernel32 "system:Kernel32.lib"

Thread :: thread.Thread

start :: proc(data: ^$T, run: proc(data: ^T), allocator := context.allocator) -> ^Thread {
	context.allocator = allocator
	return thread.create_and_start_with_poly_data(data, run)
}

is_done :: thread.is_done

join :: proc(running: ^Thread) {
	thread.join(running)
}

destroy :: thread.destroy
