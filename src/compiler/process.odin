package compiler

import "base:intrinsics"
import "core:sync"
import "core:time"

Process_Limits :: struct {
	duration:     time.Duration,
	output_bytes: int,
}

Program :: struct {
	command:   []string,
	directory: string,
	odin_root: string,
}

Ending :: enum {
	Finished,
	Cancelled,
	Not_Started,
	Timed_Out,
	Flooded,
}

Outcome :: struct {
	ending:    Ending,
	exit_code: int,
	signal:    int,
	output:    string,
}

Process_Slot :: struct {
	mutex:        sync.Mutex,
	is_cancelled: bool,
	is_running:   bool,
	process:      Process,
}

@(private)
last_start: i64

last_start_time :: proc() -> time.Tick {
	return {intrinsics.atomic_load(&last_start)}
}

cancel_process :: proc(slot: ^Process_Slot) {
	sync.guard(&slot.mutex)
	sync.atomic_store(&slot.is_cancelled, true)
	if slot.is_running {
		kill_process(slot.process)
	}
}

request_cancellation :: proc(slot: ^Process_Slot) {
	sync.atomic_store(&slot.is_cancelled, true)
}

allow_process :: proc(slot: ^Process_Slot) {
	sync.guard(&slot.mutex)
	sync.atomic_store(&slot.is_cancelled, false)
}

is_process_cancelled :: proc(slot: ^Process_Slot) -> bool {
	return sync.atomic_load(&slot.is_cancelled)
}
