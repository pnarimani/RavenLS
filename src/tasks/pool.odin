package tasks

import "../cancellation"
import "../threads"
import "../trace"
import "base:runtime"
import "core:container/queue"
import "core:sync"

Lane :: enum {
	Interactive,
	Slow,
	Background,
}

Task :: struct {
	run:       proc(data: rawptr),
	discard:   proc(data: rawptr),
	data:      rawptr,
	urgency:   threads.Urgency,
	submitted: trace.Moment,
}

Pool :: struct {
	mutex:       sync.Mutex,
	wake:        sync.Cond,
	waiting:     [Lane]queue.Queue(Task),
	running:     [Lane]int,
	workers:     []^threads.Thread,
	stopping:    bool,
	stop_signal: cancellation.Token,
	allocator:   runtime.Allocator,
}

start :: proc(pool: ^Pool, worker_count: int, allocator := context.allocator) {
	context.allocator = allocator
	pool.allocator = allocator
	for &lane in pool.waiting {
		queue.init(&lane)
	}
	pool.workers = make([]^threads.Thread, max(1, worker_count))
	for &worker in pool.workers {
		worker = threads.start(pool, run_worker)
	}
}

stop :: proc(pool: ^Pool) {
	{
		sync.guard(&pool.mutex)
		pool.stopping = true
	}
	cancellation.cancel(&pool.stop_signal)
	sync.broadcast(&pool.wake)
	for worker in pool.workers {
		threads.destroy(worker)
	}
	delete(pool.workers, pool.allocator)
	for queue.len(pool.waiting[.Background]) > 0 {
		task := queue.pop_front(&pool.waiting[.Background])
		if task.discard != nil {
			task.discard(task.data)
		}
	}
	for &lane in pool.waiting {
		queue.destroy(&lane)
	}
}

submit :: proc(pool: ^Pool, lane: Lane, run: proc(data: rawptr), data: rawptr, discard: proc(data: rawptr) = nil, urgency := threads.Urgency.Unspecified) {
	if !enqueue(pool, lane, {run, discard, data, urgency, trace.now()}) {
		if discard != nil {
			discard(data)
		}
		return
	}
	sync.signal(&pool.wake)
}

remove :: proc(pool: ^Pool, data: rawptr) -> (is_removed: bool) {
	sync.guard(&pool.mutex)
	for &lane in pool.waiting {
		for _ in 0 ..< queue.len(lane) {
			task := queue.pop_front(&lane)
			if task.data == data {
				is_removed = true
			} else {
				queue.push_back(&lane, task)
			}
		}
	}
	return
}

@(private = "file")
enqueue :: proc(pool: ^Pool, lane: Lane, task: Task) -> bool {
	sync.guard(&pool.mutex)
	if pool.stopping && lane == .Background {
		return false
	}
	queue.push_back(&pool.waiting[lane], task)
	return true
}

@(private = "file")
run_worker :: proc(pool: ^Pool) {
	URGENCIES :: [Lane]threads.Urgency {
		.Interactive = .Interactive,
		.Slow        = .Requested,
		.Background  = .Background,
	}
	urgencies := URGENCIES
	trace.name_thread("worker")
	finished: Maybe(Lane)
	threads.set_urgency(.Interactive)
	for {
		task, lane := next_task(pool, finished) or_break
		trace.note_since("tasks: waited in the queue, µs", task.submitted)
		if lane == .Interactive {
			task.run(task.data)
		} else {
			threads.set_urgency(urgencies[lane] if task.urgency == .Unspecified else task.urgency)
			task.run(task.data)
			threads.set_urgency(.Interactive)
		}
		free_all(context.temp_allocator)
		finished = lane
	}
}

@(private = "file")
next_task :: proc(pool: ^Pool, finished: Maybe(Lane)) -> (task: Task, lane: Lane, ok: bool) {
	sync.guard(&pool.mutex)
	if finished_lane, has_finished := finished.?; has_finished {
		pool.running[finished_lane] -= 1
	}
	for {
		for candidate in Lane {
			if queue.len(pool.waiting[candidate]) > 0 && has_room(pool, candidate) {
				pool.running[candidate] += 1
				return queue.pop_front(&pool.waiting[candidate]), candidate, true
			}
		}
		if pool.stopping {
			return
		}
		trace.zone("idle")
		sync.wait(&pool.wake, &pool.mutex)
	}
}

@(private = "file")
has_room :: proc(pool: ^Pool, lane: Lane) -> bool {
	workers := len(pool.workers)
	reserved := 2 if workers >= 5 else 1
	is_shared_free := pool.running[.Slow] + pool.running[.Background] < max(1, workers - reserved)
	switch lane {
	case .Interactive:
		return true
	case .Slow:
		return is_shared_free && pool.running[.Slow] < max(1, workers / 2)
	case .Background:
		return is_shared_free && pool.running[.Background] < max(1, workers - reserved - 1) && !pool.stopping
	}
	return false
}
