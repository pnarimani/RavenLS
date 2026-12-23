package tasks

import "base:runtime"
import "core:container/queue"
import "core:sync"
import "core:thread"

Lane :: enum {
	Interactive,
	Background,
}

Task :: struct {
	run:  proc(data: rawptr),
	data: rawptr,
}

Pool :: struct {
	mutex:              sync.Mutex,
	wake:               sync.Cond,
	waiting:            [Lane]queue.Queue(Task),
	workers:            []^thread.Thread,
	background_running: int,
	stopping:           bool,
	allocator:          runtime.Allocator,
}

start :: proc(pool: ^Pool, worker_count: int, allocator := context.allocator) {
	context.allocator = allocator
	pool.allocator = allocator
	for &lane in pool.waiting {
		queue.init(&lane)
	}
	pool.workers = make([]^thread.Thread, max(1, worker_count))
	for &worker in pool.workers {
		worker = thread.create_and_start_with_poly_data(pool, run_worker)
	}
}

stop :: proc(pool: ^Pool) {
	{
		sync.guard(&pool.mutex)
		pool.stopping = true
	}
	sync.broadcast(&pool.wake)
	for worker in pool.workers {
		thread.join(worker)
		thread.destroy(worker)
	}
	delete(pool.workers, pool.allocator)
	for &lane in pool.waiting {
		queue.destroy(&lane)
	}
}

submit :: proc(pool: ^Pool, lane: Lane, run: proc(data: rawptr), data: rawptr) {
	{
		sync.guard(&pool.mutex)
		queue.push_back(&pool.waiting[lane], Task{run, data})
	}
	sync.signal(&pool.wake)
}

@(private = "file")
run_worker :: proc(pool: ^Pool) {
	for {
		task, lane := next_task(pool) or_break
		task.run(task.data)
		free_all(context.temp_allocator)
		if lane == .Background {
			finish_background_task(pool)
		}
	}
}

@(private = "file")
next_task :: proc(pool: ^Pool) -> (task: Task, lane: Lane, ok: bool) {
	sync.guard(&pool.mutex)
	for {
		if queue.len(pool.waiting[.Interactive]) > 0 {
			return queue.pop_front(&pool.waiting[.Interactive]), .Interactive, true
		}
		background_limit := max(1, len(pool.workers) - 1)
		if queue.len(pool.waiting[.Background]) > 0 && pool.background_running < background_limit {
			pool.background_running += 1
			return queue.pop_front(&pool.waiting[.Background]), .Background, true
		}
		if pool.stopping {
			return
		}
		sync.wait(&pool.wake, &pool.mutex)
	}
}

@(private = "file")
finish_background_task :: proc(pool: ^Pool) {
	sync.guard(&pool.mutex)
	pool.background_running -= 1
	if queue.len(pool.waiting[.Background]) > 0 {
		sync.signal(&pool.wake)
	}
}
