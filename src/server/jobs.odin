package server

import "../arenas"
import "../cancellation"
import "../lsp"
import "../request"
import "../snapshot"
import "../tasks"
import "core:mem/virtual"
import "core:sync"

@(private)
Job :: struct {
	server: ^Server,
	arena:  ^virtual.Arena,
	id:     lsp.Request_Id,
	method: request.Method,
	params: string,
	path:   string,
	ctx:    request.Context,
}

@(private)
Running_Requests :: struct {
	mutex: sync.Mutex,
	jobs:  [dynamic]^Job,
}

@(private)
MAX_RUNNING_REQUESTS :: 10_000

@(private)
start_job :: proc(server: ^Server, method: request.Method, message: lsp.Message, arena: ^virtual.Arena) {
	context.allocator = virtual.arena_allocator(arena)
	job := new(Job)
	job.server = server
	job.arena = arena
	job.id = message.id
	job.method = method
	job.params = message.params
	if method.needs_document {
		job.path = document_path_in(server, message.params)
	}
	request.begin(&job.ctx, &server.state.client, snapshot.retain(current_view(server)), &server.semantics, &server.providers)
	job.ctx.output = {server, send_from_request}

	{
		sync.guard(&server.running.mutex)
		append(&server.running.jobs, job)
	}
	tasks.submit(&server.workers, .Slow if method.speed == .Slow else .Interactive, run_job, job)
}

@(private)
is_busy :: proc(running: ^Running_Requests) -> bool {
	sync.guard(&running.mutex)
	return len(running.jobs) >= MAX_RUNNING_REQUESTS
}

@(private)
cancel_by_id :: proc(running: ^Running_Requests, id: lsp.Request_Id) {
	sync.guard(&running.mutex)
	for job in running.jobs {
		if job.id == id {
			cancellation.cancel(&job.ctx.cancellation, .Cancelled)
		}
	}
}

@(private)
cancel_stale :: proc(running: ^Running_Requests, path: string) {
	sync.guard(&running.mutex)
	for job in running.jobs {
		if job.method.stale == .Cancel && job.path == path {
			cancellation.cancel(&job.ctx.cancellation, .Content_Modified)
		}
	}
}

@(private)
cancel_all :: proc(running: ^Running_Requests, reason: cancellation.Reason) {
	sync.guard(&running.mutex)
	for job in running.jobs {
		cancellation.cancel(&job.ctx.cancellation, reason)
	}
}

@(private = "file")
send_from_request :: proc(data: rawptr, body: string) {
	send((^Server)(data), body)
}

@(private = "file")
run_job :: proc(data: rawptr) {
	job := (^Job)(data)
	server := job.server
	arena := job.arena
	context.allocator = virtual.arena_allocator(arena)
	response := request.run(&job.ctx, job.method, job.id, job.params, job.path)
	remove_job(&server.running, job)
	send(server, response)
	request.end(&job.ctx)
	arenas.release(&server.messages, arena)
}

@(private = "file")
remove_job :: proc(running: ^Running_Requests, job: ^Job) {
	sync.guard(&running.mutex)
	for candidate, i in running.jobs {
		if candidate == job {
			unordered_remove(&running.jobs, i)
			return
		}
	}
}

@(private = "file")
document_path_in :: proc(server: ^Server, params: string) -> string {
	named: lsp.Text_Document_Params
	if !lsp.decode(params, &named) || named.text_document.uri == "" {
		return ""
	}
	return path_of_uri(server, named.text_document.uri)
}
