#+build !darwin
#+build !linux
package compiler

import "../trace"
import "base:intrinsics"
import "core:os"
import "core:strings"
import "core:sync"
import "core:time"

@(private)
Process :: os.Process

@(private = "file")
POLL_INTERVAL :: time.Millisecond

@(private)
kill_process :: proc(process: Process) {
	_ = os.process_kill(process)
}

run_program :: proc(slot: ^Process_Slot, program: Program, limits: Process_Limits, allocator := context.allocator) -> (outcome: Outcome) {
	trace.zone("compiler: run program")
	if is_process_cancelled(slot) {
		return {ending = .Cancelled}
	}
	started := time.tick_now()
	output, input, pipe_error := os.pipe()
	if pipe_error != nil {
		return {ending = .Not_Started}
	}
	defer os.close(output)
	intrinsics.atomic_store(&last_start, time.tick_now()._nsec)
	trace.begin("compiler: spawn")
	process, start_error := os.process_start({command = program.command, working_dir = program.directory, env = environment_with(program.odin_root), stdout = input, stderr = input})
	trace.end()
	os.close(input)
	if start_error != nil {
		return {ending = .Not_Started}
	}

	{
		sync.guard(&slot.mutex)
		slot.process = process
		slot.is_running = true
		if is_process_cancelled(slot) {
			kill_process(process)
		}
	}
	outcome.output, outcome.ending = read_output(slot, output, started, limits, allocator)
	if outcome.ending != .Finished {
		kill_process(process)
	}
	state := wait_for_exit(slot, process, started, limits, &outcome.ending)
	sync.guard(&slot.mutex)
	slot.is_running = false
	outcome.exit_code = state.exit_code
	if is_process_cancelled(slot) {
		outcome.ending = .Cancelled
	}
	return
}

@(private = "file")
environment_with :: proc(odin_root: string) -> []string {
	inherited, _ := os.environ(context.temp_allocator)
	environment := make([dynamic]string, context.temp_allocator)
	for variable in inherited {
		if odin_root == "" || !strings.has_prefix(variable, "ODIN_ROOT=") {
			append(&environment, variable)
		}
	}
	if odin_root != "" {
		append(&environment, strings.concatenate({"ODIN_ROOT=", odin_root}, context.temp_allocator))
	}
	return environment[:]
}

@(private = "file")
read_output :: proc(slot: ^Process_Slot, output: ^os.File, started: time.Tick, limits: Process_Limits, allocator := context.allocator) -> (text: string, ending: Ending) {
	trace.zone("compiler: read output")
	collected := make([dynamic]byte, allocator)
	buffer: [16 << 10]byte
	for {
		if is_process_cancelled(slot) {
			return string(collected[:]), .Cancelled
		}
		if len(collected) >= limits.output_bytes {
			return string(collected[:]), .Flooded
		}
		if time.tick_since(started) > limits.duration {
			return string(collected[:]), .Timed_Out
		}
		has_data, error := os.pipe_has_data(output)
		if error != nil {
			return string(collected[:]), .Finished
		}
		if !has_data {
			time.sleep(POLL_INTERVAL)
			continue
		}
		count, _ := os.read(output, buffer[:min(len(buffer), limits.output_bytes - len(collected))])
		if count <= 0 {
			return string(collected[:]), .Finished
		}
		append(&collected, ..buffer[:count])
	}
}

@(private = "file")
wait_for_exit :: proc(slot: ^Process_Slot, process: os.Process, started: time.Tick, limits: Process_Limits, ending: ^Ending) -> (state: os.Process_State) {
	trace.zone("compiler: wait for exit")
	for {
		state, _ = os.process_wait(process, POLL_INTERVAL)
		if state.exited {
			return
		}
		if ending^ == .Finished && time.tick_since(started) > limits.duration {
			ending^ = .Timed_Out
		}
		if ending^ != .Finished || is_process_cancelled(slot) {
			kill_process(process)
		}
	}
}
