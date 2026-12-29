package unit_tests

import "../../src/cancellation"
import "../../src/tasks"
import "base:runtime"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"

@(private = "file")
PATIENCE :: 5 * time.Second

@(private = "file")
Gate :: struct {
	pool:                     ^tasks.Pool,
	entered, open, finished:  sync.Sema,
	count, discarded:         int,
}

@(private = "file")
count_task :: proc(data: rawptr) {
	gate := (^Gate)(data)
	sync.atomic_add(&gate.count, 1)
	sync.post(&gate.finished)
}

@(private = "file")
blocked_task :: proc(data: rawptr) {
	gate := (^Gate)(data)
	sync.post(&gate.entered)
	sync.wait(&gate.open)
	count_task(data)
}

@(private = "file")
task_that_waits_for_the_stop_signal :: proc(data: rawptr) {
	gate := (^Gate)(data)
	sync.post(&gate.entered)
	for !cancellation.is_cancelled(&gate.pool.stop_signal) {
		thread.yield()
	}
	count_task(data)
}

@(private = "file")
discard_task :: proc(data: rawptr) {
	gate := (^Gate)(data)
	sync.atomic_add(&gate.discarded, 1)
}

@(private = "file")
wait_for_entries :: proc(t: ^testing.T, gate: ^Gate, count: int, loc := #caller_location) {
	for i in 0 ..< count {
		testing.expectf(t, sync.wait_with_timeout(&gate.entered, PATIENCE), "only %d of %d tasks started", i, count, loc = loc)
	}
}

@(test)
stopping_a_pool_finishes_requests :: proc(t: ^testing.T) {
	for worker_count in 1 ..= 4 {
		gate: Gate
		pool: tasks.Pool
		tasks.start(&pool, worker_count)
		for _ in 0 ..< 500 {
			tasks.submit(&pool, .Interactive, count_task, &gate)
			tasks.submit(&pool, .Slow, count_task, &gate)
		}
		tasks.stop(&pool)
		testing.expect_value(t, gate.count, 1000)
	}
}

@(test)
stopping_a_pool_discards_waiting_background_work_and_signals_running_work :: proc(t: ^testing.T) {
	pool: tasks.Pool
	tasks.start(&pool, 2)
	gate := Gate{pool = &pool}
	tasks.submit(&pool, .Background, task_that_waits_for_the_stop_signal, &gate)
	wait_for_entries(t, &gate, 1)
	for _ in 0 ..< 200 {
		tasks.submit(&pool, .Background, blocked_task, &gate, discard_task)
	}
	tasks.stop(&pool)
	testing.expect_value(t, gate.count, 1)
	testing.expect_value(t, gate.discarded, 200)
}

@(test)
two_quick_requests_start_at_once_while_background_work_waits :: proc(t: ^testing.T) {
	blocked, interactive: Gate
	pool: tasks.Pool
	tasks.start(&pool, 8)
	for _ in 0 ..< 20 {
		tasks.submit(&pool, .Background, blocked_task, &blocked)
	}
	wait_for_entries(t, &blocked, 5)
	testing.expect(t, !sync.wait_with_timeout(&blocked.entered, 50 * time.Millisecond), "background work left no worker for slow requests")
	for _ in 0 ..< 2 {
		tasks.submit(&pool, .Interactive, blocked_task, &interactive)
	}
	wait_for_entries(t, &interactive, 2)

	sync.post(&interactive.open, 2)
	sync.post(&blocked.open, 20)
	tasks.stop(&pool)
}

@(test)
background_work_never_occupies_every_worker :: proc(t: ^testing.T) {
	blocked, interactive: Gate
	pool: tasks.Pool
	tasks.start(&pool, 4)
	for _ in 0 ..< 8 {
		tasks.submit(&pool, .Background, blocked_task, &blocked)
	}
	wait_for_entries(t, &blocked, 2)
	testing.expect(t, !sync.wait_with_timeout(&blocked.entered, 50 * time.Millisecond), "background work took a worker kept for quick requests")
	tasks.submit(&pool, .Interactive, count_task, &interactive)
	testing.expect(t, sync.wait_with_timeout(&interactive.finished, PATIENCE), "the interactive task had to wait for background work")

	sync.post(&blocked.open, 8)
	for _ in 0 ..< 8 {
		testing.expect(t, sync.wait_with_timeout(&blocked.finished, PATIENCE), "waiting background work never ran")
	}
	tasks.stop(&pool)
	testing.expect_value(t, blocked.count, 8)
}

@(test)
slow_requests_leave_room_for_quick_ones_and_for_background_work :: proc(t: ^testing.T) {
	slow, background, interactive: Gate
	pool: tasks.Pool
	tasks.start(&pool, 4)
	for _ in 0 ..< 16 {
		tasks.submit(&pool, .Slow, blocked_task, &slow)
	}
	wait_for_entries(t, &slow, 2)
	tasks.submit(&pool, .Background, blocked_task, &background)
	wait_for_entries(t, &background, 1)
	tasks.submit(&pool, .Interactive, count_task, &interactive)
	testing.expect(t, sync.wait_with_timeout(&interactive.finished, PATIENCE), "a quick request had to wait for slow ones")
	testing.expect(t, !sync.wait_with_timeout(&slow.entered, 50 * time.Millisecond), "slow requests took more than half of the workers")

	sync.post(&slow.open, 16)
	sync.post(&background.open)
	tasks.stop(&pool)
	testing.expect_value(t, slow.count, 16)
}

@(test)
interactive_work_overtakes_everything_that_waits :: proc(t: ^testing.T) {
	first, waiting, interactive: Gate
	pool: tasks.Pool
	tasks.start(&pool, 1)
	tasks.submit(&pool, .Interactive, blocked_task, &first)
	wait_for_entries(t, &first, 1)
	tasks.submit(&pool, .Slow, blocked_task, &waiting)
	tasks.submit(&pool, .Background, blocked_task, &waiting)
	tasks.submit(&pool, .Interactive, count_task, &interactive)
	sync.post(&first.open)
	testing.expect(t, sync.wait_with_timeout(&interactive.finished, PATIENCE), "waiting work ran first")
	sync.post(&waiting.open, 2)
	tasks.stop(&pool)
}

@(private = "file")
Temporary_Use :: struct {
	before:   [4]uint,
	taken:    int,
	finished: sync.Sema,
}

@(test)
workers_give_back_temporary_memory_after_every_task :: proc(t: ^testing.T) {
	use: Temporary_Use
	pool: tasks.Pool
	tasks.start(&pool, 1)
	for _ in use.before {
		tasks.submit(&pool, .Interactive, proc(data: rawptr) {
			use := (^Temporary_Use)(data)
			use.before[use.taken] = temporary_memory_in_use()
			use.taken += 1
			_ = make([]byte, 1 << 20, context.temp_allocator)
			sync.post(&use.finished)
		}, &use)
		testing.expect(t, sync.wait_with_timeout(&use.finished, PATIENCE))
	}
	tasks.stop(&pool)
	for used in use.before {
		testing.expect(t, used < 1 << 20)
	}
}

temporary_memory_in_use :: proc() -> uint {
	return (^runtime.Default_Temp_Allocator)(context.temp_allocator.data).arena.total_used
}

@(private = "file")
Parts :: struct {
	run: [100]int,
}

@(private = "file")
count_part :: proc(data: rawptr, index: int) {
	sync.atomic_add(&(^Parts)(data).run[index], 1)
}

@(test)
spread_work_runs_every_part_once :: proc(t: ^testing.T) {
	for worker_count in 1 ..= 8 {
		pool: tasks.Pool
		tasks.start(&pool, worker_count)
		parts: Parts
		tasks.spread(&pool, len(parts.run), &parts, count_part)
		tasks.stop(&pool)
		for count, index in parts.run {
			testing.expectf(t, count == 1, "part %d ran %d times with %d workers", index, count, worker_count)
		}
	}
}

@(test)
spread_work_finishes_when_no_worker_is_free :: proc(t: ^testing.T) {
	pool: tasks.Pool
	tasks.start(&pool, 2)
	gate := Gate{pool = &pool}
	for _ in 0 ..< 2 {
		tasks.submit(&pool, .Interactive, blocked_task, &gate)
	}
	wait_for_entries(t, &gate, 2)

	parts: Parts
	tasks.spread(&pool, len(parts.run), &parts, count_part)

	for count, index in parts.run {
		testing.expectf(t, count == 1, "part %d ran %d times", index, count)
	}
	sync.post(&gate.open, 2)
	tasks.stop(&pool)
}
