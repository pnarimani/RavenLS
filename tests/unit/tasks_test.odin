package unit_tests

import "../../src/tasks"
import "core:sync"
import "core:testing"
import "core:time"

@(private = "file")
Gate :: struct {
	open:     sync.Sema,
	finished: sync.Sema,
	count:    int,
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
	sync.wait(&gate.open)
	count_task(data)
}

@(test)
stopping_a_pool_finishes_everything_submitted :: proc(t: ^testing.T) {
	for worker_count in 1 ..= 4 {
		gate: Gate
		pool: tasks.Pool
		tasks.start(&pool, worker_count)
		for _ in 0 ..< 500 {
			tasks.submit(&pool, .Background, count_task, &gate)
			tasks.submit(&pool, .Interactive, count_task, &gate)
		}
		tasks.stop(&pool)
		testing.expect_value(t, gate.count, 1000)
	}
}

@(test)
background_work_never_occupies_every_worker :: proc(t: ^testing.T) {
	blocked, interactive: Gate
	pool: tasks.Pool
	tasks.start(&pool, 2)
	for _ in 0 ..< 4 {
		tasks.submit(&pool, .Background, blocked_task, &blocked)
	}
	tasks.submit(&pool, .Interactive, count_task, &interactive)
	testing.expect(t, sync.wait_with_timeout(&interactive.finished, 5 * time.Second), "the interactive task had to wait for background work")

	sync.post(&blocked.open, 4)
	tasks.stop(&pool)
	testing.expect_value(t, blocked.count, 4)
}

@(test)
interactive_work_overtakes_waiting_background_work :: proc(t: ^testing.T) {
	first, background, interactive: Gate
	pool: tasks.Pool
	tasks.start(&pool, 1)
	tasks.submit(&pool, .Interactive, blocked_task, &first)
	tasks.submit(&pool, .Background, blocked_task, &background)
	tasks.submit(&pool, .Interactive, count_task, &interactive)
	sync.post(&first.open)
	testing.expect(t, sync.wait_with_timeout(&interactive.finished, 5 * time.Second), "background work ran first")
	sync.post(&background.open)
	tasks.stop(&pool)
}
