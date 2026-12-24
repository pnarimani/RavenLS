package server

import "../cancellation"
import "../request"
import "../tasks"
import "../workspace"
import "core:sync"

SOURCES_DURING_A_SEARCH :: 24 << 20

@(private)
Large_Searches :: struct {
	mutex:      sync.Mutex,
	is_running: bool,
	waiting:    [dynamic]^Job,
}

@(private)
take_turn :: proc(data: rawptr) -> bool {
	job := (^Job)(data)
	server := job.server
	if !job.is_large {
		job.is_large = true
		return false
	}
	if !claim(&server.large_searches) {
		return false
	}
	workspace.limit_sources(&server.sources, SOURCES_DURING_A_SEARCH)
	return true
}

@(private = "file")
claim :: proc(searches: ^Large_Searches) -> bool {
	sync.guard(&searches.mutex)
	if searches.is_running {
		return false
	}
	searches.is_running = true
	return true
}

@(private)
give_turn_back :: proc(server: ^Server) {
	if next := pass_turn_on(server); next != nil {
		submit_job(next)
	}
}

@(private = "file")
pass_turn_on :: proc(server: ^Server) -> ^Job {
	searches := &server.large_searches
	sync.guard(&searches.mutex)
	if len(searches.waiting) == 0 {
		searches.is_running = false
		workspace.limit_sources(&server.sources, workspace.DEFAULT_SOURCE_BUDGET)
		return nil
	}
	workspace.limit_sources(&server.sources, SOURCES_DURING_A_SEARCH)
	next := pop_front(&searches.waiting)
	next.ctx.has_turn = true
	return next
}

@(private)
wait_for_turn :: proc(job: ^Job) {
	request.pause(&job.ctx)
	{
		searches := &job.server.large_searches
		sync.guard(&searches.mutex)
		if searches.is_running && !cancellation.is_cancelled(&job.ctx.cancellation) {
			append(&searches.waiting, job)
			return
		}
	}
	submit_job(job)
}

@(private)
wake_cancelled :: proc(job: ^Job) {
	{
		searches := &job.server.large_searches
		sync.guard(&searches.mutex)
		position := -1
		for candidate, i in searches.waiting {
			if candidate == job {
				position = i
			}
		}
		if position < 0 {
			return
		}
		ordered_remove(&searches.waiting, position)
	}
	submit_job(job)
}

@(private)
submit_job :: proc(job: ^Job) {
	is_slow := job.is_large || job.method.speed == .Slow
	is_answer_known := cancellation.is_cancelled(&job.ctx.cancellation)
	tasks.submit(&job.server.workers, .Slow if is_slow && !is_answer_known else .Interactive, run_job, job)
}
