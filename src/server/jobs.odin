package server

import "../arenas"
import "../cancellation"
import "../lsp"
import "../request"
import "../service"
import "../snapshot"
import "core:mem/virtual"
import "core:strings"
import "core:sync"

@(private)
Job :: struct {
	server: ^Server,
	arena:  ^virtual.Arena,
	id:     lsp.Request_Id,
	method: request.Method,
	params: string,
	path:   string,
	shared: request.Shared,
	ctx:    request.Context,

	is_large: bool,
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
	request.begin(&job.ctx, &job.shared, &server.state.client, snapshot.retain(current_view(server)), &server.semantics, &server.providers)
	job.ctx.output = {server, send_from_request, change_from_request, want_from_request}
	job.ctx.turns = {job, take_turn}
	job.ctx.results = &server.results

	{
		sync.guard(&server.running.mutex)
		append(&server.running.jobs, job)
	}
	submit_job(job)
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
			cancel_job(job, .Cancelled)
		}
	}
}

@(private)
cancel_stale :: proc(running: ^Running_Requests, path: string) {
	sync.guard(&running.mutex)
	for job in running.jobs {
		if job.method.stale == .Cancel_For_Any_Document || job.method.stale == .Cancel && job.path == path {
			cancel_job(job, .Content_Modified)
		}
	}
}

@(private)
cancel_all :: proc(running: ^Running_Requests, reason: cancellation.Reason) {
	sync.guard(&running.mutex)
	for job in running.jobs {
		cancel_job(job, reason)
	}
}

@(private = "file")
cancel_job :: proc(job: ^Job, reason: cancellation.Reason) {
	cancellation.cancel(&job.ctx.cancellation, reason)
	wake_cancelled(job)
}

@(private = "file")
send_from_request :: proc(data: rawptr, body: string) {
	send((^Server)(data), body)
}

@(private = "file")
Wanted_Platform :: struct {
	server:        ^Server,
	configuration: int,
}

@(private = "file")
want_from_request :: proc(data: rawptr, configuration: int) {
	server := (^Server)(data)
	wanted := new(Wanted_Platform, server.allocator)
	wanted^ = {server, configuration}
	deliver(&server.inbox, {call = {apply_wanted, discard_wanted, wanted}})
}

@(private = "file")
apply_wanted :: proc(data: rawptr, owner: ^service.Owner) {
	wanted := (^Wanted_Platform)(data)
	tell_platform_wanted(wanted.server, wanted.configuration)
	discard_wanted(data)
}

@(private = "file")
discard_wanted :: proc(data: rawptr) {
	wanted := (^Wanted_Platform)(data)
	free(wanted, wanted.server.allocator)
}

@(private = "file")
Reported_Change :: struct {
	server: ^Server,
	path:   string,
}

@(private = "file")
change_from_request :: proc(data: rawptr, path: string) {
	server := (^Server)(data)
	change := new(Reported_Change, server.allocator)
	change^ = {server, strings.clone(path, server.allocator)}
	deliver(&server.inbox, {call = {apply_change, discard_change, change}})
}

@(private = "file")
apply_change :: proc(data: rawptr, owner: ^service.Owner) {
	change := (^Reported_Change)(data)
	file_changed_on_disk(change.server, change.path)
	discard_change(data)
}

@(private = "file")
discard_change :: proc(data: rawptr) {
	change := (^Reported_Change)(data)
	allocator := change.server.allocator
	delete(change.path, allocator)
	free(change, allocator)
}

@(private)
run_job :: proc(data: rawptr) {
	job := (^Job)(data)
	server := job.server
	arena := job.arena
	context.allocator = virtual.arena_allocator(arena)
	response := request.run(&job.ctx, job.method, job.id, job.params, job.path)
	if job.ctx.needs_turn {
		wait_for_turn(job)
		return
	}
	remove_job(&server.running, job)
	send(server, response)
	request.end(&job.ctx)
	had_turn, turn := job.ctx.has_turn, job.ctx.turn
	arenas.release(&server.messages, arena)
	if had_turn {
		give_turn_back(server, turn)
	}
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
