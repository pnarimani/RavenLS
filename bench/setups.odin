package bench

import "base:runtime"

Setup :: struct {
	build:     proc(),
	tear_down: proc(),
	is_built:  bool,
}

@(private = "file")
built: [dynamic]^Setup

use_setup :: proc(setup: ^Setup) {
	if setup.is_built {
		return
	}
	context.allocator = runtime.heap_allocator()
	setup.build()
	setup.is_built = true
	append(&built, setup)
}

close_setup :: proc(setup: ^Setup) {
	for each, i in built {
		if each == setup {
			ordered_remove(&built, i)
			setup.tear_down()
			setup.is_built = false
			return
		}
	}
}

close_setups :: proc() {
	for len(built) > 0 {
		close_setup(built[len(built) - 1])
	}
	delete(built)
	built = nil
}
