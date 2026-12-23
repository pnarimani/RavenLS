package unit_tests

import "../../src/features"
import "../../src/server"
import "../../src/threads"
import "base:runtime"
import "core:io"
import "core:mem"
import "core:sync"
import "core:testing"
import "core:time"

@(private = "file")
SESSION :: "Content-Length: 44\r\n\r\n" + `{"jsonrpc":"2.0","id":1,"method":"shutdown"}` + "Content-Length: 33\r\n\r\n" + `{"jsonrpc":"2.0","method":"exit"}`

@(private = "file")
Slow_Input :: struct {
	is_sent:  bool,
	is_woken: sync.Sema,
	is_done:  bool,
}

@(private = "file")
read_slowly :: proc(data: rawptr, mode: io.Stream_Mode, p: []byte, offset: i64, whence: io.Seek_From) -> (count: i64, error: io.Error) {
	input := (^Slow_Input)(data)
	if mode != .Read {
		return 0, .Unsupported
	}
	if !input.is_sent {
		input.is_sent = true
		return i64(copy(p, SESSION)), nil
	}
	sync.sema_wait_with_timeout(&input.is_woken, 2 * time.Second)
	time.sleep(100 * time.Millisecond)
	sync.atomic_store(&input.is_done, true)
	return 0, .EOF
}

@(test)
the_server_wakes_its_reader_and_waits_for_it :: proc(t: ^testing.T) {
	tracker: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracker, runtime.heap_allocator(), runtime.heap_allocator())
	defer mem.tracking_allocator_destroy(&tracker)
	context.allocator = mem.tracking_allocator(&tracker)
	input: Slow_Input
	started := time.tick_now()
	running := server.start({features = features.ALL, worker_count = 2, output = {nil, proc(data: rawptr, body: string) {}}})
	server.serve(running, {{read_slowly, &input}, &input, proc(data: rawptr, reading: ^threads.Thread) {
		sync.sema_post(&(^Slow_Input)(data).is_woken)
	}})
	testing.expect(t, sync.atomic_load(&input.is_done), "the reader is still running")
	testing.expect(t, time.tick_since(started) < time.Second, "nobody woke the reader")
	testing.expect_value(t, len(tracker.allocation_map), 0)
}
