package bench

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

LOW_MEMORY :: 300 << 20
MEASURE_MEMORY :: "--measure-memory"

run_memory :: proc(name: string, memory: Memory) -> (passed: bool) {
	state, output, _, error := os.process_exec({command = {os.args[0], MEASURE_MEMORY, name}}, context.allocator)
	peak, read := strconv.parse_int(strings.trim_space(string(output)))
	if error != nil || state.exit_code != 0 || !read {
		fmt.printfln("%-66s DID NOT FINISH", name)
		return false
	}
	passed = peak <= memory.limit
	fmt.printfln("%-66s %11s %11s %11s %11s %s", name, "", "", megabytes(peak), megabytes(memory.limit), "PASSED" if passed else "TOO MUCH")
	return
}

measure_memory :: proc(name: string) {
	for benchmark in ALL {
		if memory, is_memory := benchmark.kind.(Memory); is_memory && benchmark.name == name {
			simulated.pressure = .Low
			memory.run()
			fmt.println(peak_memory())
			close_setups()
		}
	}
}

@(private = "file")
megabytes :: proc(bytes: int) -> string {
	return fmt.tprintf("%.1f MB", f64(bytes) / (1 << 20))
}
