package testkit

import "core:time"

import "../../src/compiler"

@(private = "file")
RUN_LIMITS :: compiler.Process_Limits {
	duration     = 10 * time.Minute,
	output_bytes = 16 << 20,
}

run :: proc(command: []string, allocator := context.allocator) -> (output: string, succeeded: bool) {
	arguments := make([dynamic]string, context.temp_allocator)
	when ODIN_OS != .Windows {
		append(&arguments, "/usr/bin/env")
	}
	append(&arguments, ..command)
	slot: compiler.Process_Slot
	outcome := compiler.run_program(&slot, {command = arguments[:]}, RUN_LIMITS, allocator)
	return outcome.output, outcome.ending == .Finished && outcome.exit_code == 0 && outcome.signal == 0
}
