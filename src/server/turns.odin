package server

import "../cancellation"
import "../request"
import "../tasks"
import "core:sync"

@(private = "file")
WORKERS_WITH_TWO_SLOW_SLOTS :: 4

@(private)
Line :: struct {
	mutex:      sync.Mutex,
	is_running: bool,
	waiting:    [dynamic]^Job,
}

@(private)
take_turn :: proc(data: rawptr, turn: request.Turn) -> bool {
	job := (^Job)(data)
	server := job.server
	if turn == .Large_Search && !job.is_large {
		job.is_large = true
		return false
	}
	if !claim(&server.turns[turn]) {
		return false
	}
	if turn == .Large_Search {
		note_search(server, true)
	}
	return true
}

@(private = "file")
claim :: proc(line: ^Line) -> bool {
	sync.guard(&line.mutex)
	if line.is_running {
		return false
	}
	line.is_running = true
	return true
}

@(private)
give_turn_back :: proc(server: ^Server, turn: request.Turn) {
	if next := pass_turn_on(server, turn); next != nil {
		submit_job(next)
	}
}

@(private = "file")
pass_turn_on :: proc(server: ^Server, turn: request.Turn) -> ^Job {
	line := &server.turns[turn]
	sync.guard(&line.mutex)
	if len(line.waiting) == 0 {
		line.is_running = false
		if turn == .Large_Search {
			note_search(server, false)
		}
		return nil
	}
	if turn == .Large_Search {
		note_search(server, true)
	}
	next := pop_front(&line.waiting)
	next.ctx.has_turn = true
	return next
}

@(private)
wait_for_turn :: proc(job: ^Job) {
	request.pause(&job.ctx)
	{
		line := &job.server.turns[job.ctx.turn]
		sync.guard(&line.mutex)
		if line.is_running && !cancellation.is_cancelled(&job.ctx.cancellation) {
			append(&line.waiting, job)
			return
		}
	}
	submit_job(job)
}

@(private)
wake_cancelled :: proc(job: ^Job) {
	if leave_owner(job) {
		submit_job(job)
		return
	}
	if leave_line(job) {
		submit_job(job)
	}
}

@(private)
leave_line :: proc(job: ^Job) -> bool {
	for &line in job.server.turns {
		if leave(&line, job) {
			return true
		}
	}
	return false
}

@(private = "file")
leave :: proc(line: ^Line, job: ^Job) -> bool {
	sync.guard(&line.mutex)
	for candidate, i in line.waiting {
		if candidate == job {
			ordered_remove(&line.waiting, i)
			return true
		}
	}
	return false
}

@(private)
submit_job :: proc(job: ^Job) {
	if job.method.speed == .Large && len(job.server.workers.workers) >= WORKERS_WITH_TWO_SLOW_SLOTS {
		job.is_large = true
	}
	is_slow := job.is_large || job.method.speed == .Slow
	is_answer_known := cancellation.is_cancelled(&job.ctx.cancellation)
	tasks.submit(&job.server.workers, .Slow if is_slow && !is_answer_known else .Interactive, run_job, job)
}
