package bench

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

LOW_MEMORY :: 300 << 20
MEASURE_MEMORY :: "--measure-memory"

run_memory_rounds :: proc(name: string, memory: Memory) -> (passed: bool) {
	rounds: [ROUND_COUNT]int
	fmt.printfln("%-44s %10s %10s", "benchmark", "peak", "limit")
	for &peak in rounds {
		state, output, _, error := os.process_exec({command = {os.args[0], MEASURE_MEMORY, name}}, context.allocator)
		read: bool
		peak, read = strconv.parse_int(strings.trim_space(string(output)))
		if error != nil || state.exit_code != 0 || !read {
			fmt.printfln("%-44s DID NOT FINISH", name)
			return false
		}
		fmt.printfln("%-44s %10s %10s", name, megabytes(peak), megabytes(memory.limit))
	}
	slice.sort(rounds[:])
	typical := rounds[ROUND_COUNT / 2]
	passed = typical <= memory.limit
	fmt.printfln("%-44s %s: the median peak is %s", name, "PASSED" if passed else "TOO MUCH", megabytes(typical))
	return
}

measure_memory :: proc(name: string) {
	for benchmark in ALL {
		if memory, is_memory := benchmark.kind.(Memory); is_memory && benchmark.name == name {
			simulated.pressure = .Low
			memory.run()
			fmt.println(peak_memory())
		}
	}
}

@(private = "file")
megabytes :: proc(bytes: int) -> string {
	return fmt.tprintf("%.1f MB", f64(bytes) / (1 << 20))
}
