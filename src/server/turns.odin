package server

import "../cancellation"
import "../request"
import "../tasks"
import "core:strings"
import "core:sync"

@(private = "file")
WORKERS_WITH_TWO_SLOW_SLOTS :: 4

@(private)
Line :: struct {
	is_running: bool,
	waiting:    [dynamic]^Job,
}

@(private)
Lines :: struct {
	mutex:       sync.Mutex,
	search:      Line,
	decorations: map[string]Line,
}

@(private)
init_lines :: proc(lines: ^Lines) {
	lines.search.waiting = make([dynamic]^Job)
	lines.decorations = make(map[string]Line)
}

@(private)
destroy_lines :: proc(lines: ^Lines) {
	for path, line in lines.decorations {
		delete(line.waiting)
		delete(path)
	}
	delete(lines.decorations)
	delete(lines.search.waiting)
}

@(private = "file")
line_of :: proc(lines: ^Lines, turn: request.Turn, path: string) -> ^Line {
	switch turn {
	case .Large_Search:
	case .Decoration:
		if line, is_known := &lines.decorations[path]; is_known {
			return line
		}
		key := strings.clone(path, lines.decorations.allocator)
		lines.decorations[key] = {waiting = make([dynamic]^Job, lines.decorations.allocator)}
		return &lines.decorations[key]
	}
	return &lines.search
}

@(private = "file")
forget_line :: proc(lines: ^Lines, path: string) {
	key, line := delete_key(&lines.decorations, path)
	delete(line.waiting)
	delete(key, lines.decorations.allocator)
}

@(private)
take_turn :: proc(data: rawptr, turn: request.Turn) -> bool {
	job := (^Job)(data)
	server := job.server
	if turn == .Large_Search && !job.is_large {
		job.is_large = true
		return false
	}
	sync.guard(&server.turns.mutex)
	line := line_of(&server.turns, turn, job.path)
	if line.is_running {
		return false
	}
	line.is_running = true
	if turn == .Large_Search {
		note_search(server, true)
	}
	return true
}

@(private)
give_turn_back :: proc(server: ^Server, turn: request.Turn, path: string) {
	if next := pass_turn_on(server, turn, path); next != nil {
		submit_job(next)
	}
}

@(private = "file")
pass_turn_on :: proc(server: ^Server, turn: request.Turn, path: string) -> ^Job {
	sync.guard(&server.turns.mutex)
	line := line_of(&server.turns, turn, path)
	if len(line.waiting) == 0 {
		line.is_running = false
		switch turn {
		case .Large_Search:
			note_search(server, false)
		case .Decoration:
			forget_line(&server.turns, path)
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
		lines := &job.server.turns
		sync.guard(&lines.mutex)
		line := line_of(lines, job.ctx.turn, job.path)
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
	lines := &job.server.turns
	sync.guard(&lines.mutex)
	if leave(&lines.search, job) {
		return true
	}
	line, is_known := &lines.decorations[job.path]
	return is_known && leave(line, job)
}

@(private = "file")
leave :: proc(line: ^Line, job: ^Job) -> bool {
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
