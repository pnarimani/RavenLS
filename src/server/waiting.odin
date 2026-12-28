package server

import "../arenas"
import "../index"
import "../request"
import "../service"
import "../snapshot"
import "core:slice"

@(private)
wait_for_owner :: proc(job: ^Job) {
	server := job.server
	request.pause(&job.ctx)
	if job.ctx.has_turn {
		job.ctx.has_turn = false
		give_turn_back(server, job.ctx.turn)
	}
	deliver(&server.inbox, {call = {park_job, discard_parked, job}})
}

@(private = "file")
park_job :: proc(data: rawptr, owner: ^service.Owner) {
	job := (^Job)(data)
	if request.is_cancelled(&job.ctx) {
		submit_job(job)
		return
	}
	job.needed = u64(job.server.state.root.disk_revision)
	append(&job.server.waiting_for_index, job)
}

@(private = "file")
discard_parked :: proc(data: rawptr) {
	job := (^Job)(data)
	server := job.server
	remove_job(&server.running, job)
	arena := job.arena
	request.end(&job.ctx)
	arenas.release(&server.messages, arena)
}

@(private)
leave_owner :: proc(job: ^Job) -> bool {
	waiting := &job.server.waiting_for_index
	at := slice.linear_search(waiting[:], job) or_return
	ordered_remove(waiting, at)
	return true
}

@(private)
resume_covered :: proc(server: ^Server) {
	if len(server.waiting_for_index) == 0 {
		return
	}
	view := current_view(server)
	if view.index == nil {
		return
	}
	covered := u64(index.covered_revision(view.index))
	#reverse for job, i in server.waiting_for_index {
		if covered == 0 || covered < job.needed {
			continue
		}
		ordered_remove(&server.waiting_for_index, i)
		job.ctx.index_resumes += 1
		request.replace_view(&job.ctx, snapshot.retain(view))
		submit_job(job)
	}
}
