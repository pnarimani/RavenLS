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
		give_turn_back(server, job.ctx.turn, job.path)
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
	server := job.server
	if job.ctx.waits == .Verified {
		job.needed = u64(server.intake.verifications + 1)
		server.intake.must_verify = true
		append(&server.waiting_for_verify, job)
		return
	}
	job.needed = u64(server.state.root.disk_revision)
	request.replace_view(&job.ctx, snapshot.retain(current_view(server)))
	append(&server.waiting_for_index, job)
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
	for waiting in ([]^[dynamic]^Job{&job.server.waiting_for_verify, &job.server.waiting_for_index}) {
		if at, is_waiting := slice.linear_search(waiting[:], job); is_waiting {
			ordered_remove(waiting, at)
			return true
		}
	}
	return false
}

@(private)
resume_verified :: proc(server: ^Server, verification: int) {
	#reverse for job, i in server.waiting_for_verify {
		if u64(verification) < job.needed {
			continue
		}
		ordered_remove(&server.waiting_for_verify, i)
		job.ctx.is_verified = true
		request.replace_view(&job.ctx, snapshot.retain(current_view(server)))
		submit_job(job)
	}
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
