package server

import "../arenas"
import "../lsp"
import "../request"
import "../tasks"
import "../workspace"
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
start_job :: proc(server: ^Server, method: request.Method, message: lsp.Message, arena: ^virtual.Arena) {
	context.allocator = virtual.arena_allocator(arena)
	job := new(Job)
	job.server = server
	job.arena = arena
	job.id = message.id
	job.method = method
	job.params = message.params
	job.path = document_path_in(message.params)
	job.ctx.client = &server.state.client
	job.ctx.view = workspace.retain_view(current_view(server))
	job.ctx.held_files.allocator = context.allocator
	{
		sync.guard(&server.running.mutex)
		append(&server.running.jobs, job)
	}
	tasks.submit(&server.workers, .Interactive, run_job, job)
}

@(private)
cancel_by_id :: proc(running: ^Running_Requests, id: lsp.Request_Id) {
	sync.guard(&running.mutex)
	for job in running.jobs {
		if job.id == id {
			request.cancel(&job.ctx, .Cancelled)
		}
	}
}

@(private)
cancel_stale :: proc(running: ^Running_Requests, path: string) {
	sync.guard(&running.mutex)
	for job in running.jobs {
		if job.method.stale == .Cancel && job.path == path && !request.is_cancelled(&job.ctx) {
			request.cancel(&job.ctx, .Content_Modified)
		}
	}
}

@(private)
cancel_all :: proc(running: ^Running_Requests, reason: request.Cancellation) {
	sync.guard(&running.mutex)
	for job in running.jobs {
		request.cancel(&job.ctx, reason)
	}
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
	request.release(&job.ctx)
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
document_path_in :: proc(params: string) -> string {
	named: lsp.Text_Document_Params
	if !lsp.decode(params, &named) || named.text_document.uri == "" {
		return ""
	}
	path, _ := workspace.path_from_uri(named.text_document.uri)
	return path
}
