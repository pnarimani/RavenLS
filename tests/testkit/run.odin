package testkit

import "core:time"

import "../../src/services/checking"

@(private = "file")
RUN_LIMITS :: checking.Process_Limits {
	duration     = 10 * time.Minute,
	output_bytes = 16 << 20,
}

run :: proc(command: []string, allocator := context.allocator) -> (output: string, succeeded: bool) {
	arguments := make([dynamic]string, context.temp_allocator)
	when ODIN_OS != .Windows {
		append(&arguments, "/usr/bin/env")
	}
	append(&arguments, ..command)
	slot: checking.Process_Slot
	outcome := checking.run_program(&slot, {command = arguments[:]}, RUN_LIMITS, allocator)
	return outcome.output, outcome.ending == .Finished && outcome.exit_code == 0 && outcome.signal == 0
}
