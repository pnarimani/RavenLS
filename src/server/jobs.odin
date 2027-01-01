package server

import "../arenas"
import "../cancellation"
import "../lsp"
import "../request"
import "../service"
import "../snapshot"
import "../tasks"
import "../trace"
import "../workspace"
import "core:mem/virtual"
import "core:strings"
import "core:sync"

@(private)
Job :: struct {
	server:     ^Server,
	arena:      ^virtual.Arena,
	id:         lsp.Request_Id,
	method:     request.Method,
	params:     string,
	path:       string,
	unresolved: string,
	uri:        string,
	shared:     request.Shared,
	ctx:        request.Context,

	is_large: bool,
	arrived:  trace.Moment,
	needed:   u64,
}

@(private)
Running_Requests :: struct {
	mutex: sync.Mutex,
	jobs:  [dynamic]^Job,
}

@(private)
MAX_RUNNING_REQUESTS :: 10_000

@(private)
start_job :: proc(server: ^Server, method: request.Method, message: lsp.Message, arena: ^virtual.Arena, arrived: trace.Moment) {
	trace.zone("server: start job", method.name)
	context.allocator = virtual.arena_allocator(arena)
	job := new(Job)
	job.server = server
	job.arena = arena
	job.id = message.id
	job.method = method
	job.params = message.params
	job.arrived = arrived
	if method.needs_document {
		job.uri, job.path, job.unresolved = document_in(server, message.params)
	}
	request.begin(&job.ctx, &job.shared, &server.state.client, snapshot.retain(current_view(server)), &server.semantics, &server.providers)
	job.ctx.output = {server, send_from_request, change_from_request}
	job.ctx.turns = {job, take_turn}
	job.ctx.results = &server.results

	{
		sync.guard(&server.running.mutex)
		append(&server.running.jobs, job)
	}
	if method.replaces {
		replace_older(server, job)
	}
	if !wait_for_changes(server, job) {
		submit_job(job)
	}
}

@(private = "file")
replace_older :: proc(server: ^Server, newer: ^Job) {
	older := make([dynamic]^Job, context.temp_allocator)
	{
		sync.guard(&server.running.mutex)
		for job in server.running.jobs {
			if job != newer && asks_the_same(job, newer) && (tasks.remove(&server.workers, job) || leave_intake(server, job) || leave_line(job)) {
				append(&older, job)
			}
		}
	}
	for job in older {
		drop_replaced(job)
	}
}

@(private = "file")
asks_the_same :: proc(older, newer: ^Job) -> bool {
	if older.method.name != newer.method.name || older.uri != newer.uri {
		return false
	}
	return !newer.method.has_range || older.params == newer.params
}

@(private = "file")
drop_replaced :: proc(job: ^Job) {
	server := job.server
	send(server, lsp.encode_error(job.id, .Request_Cancelled, "a newer request replaced this one"))
	remove_job(&server.running, job)
	arena := job.arena
	request.end(&job.ctx)
	if job.ctx.has_turn {
		give_turn_back(server, job.ctx.turn, job.path)
	}
	arenas.release(&server.messages, arena)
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
	trace.zone("server: cancel stale", path)
	sync.guard(&running.mutex)
	for job in running.jobs {
		if job.method.stale == .Cancel_For_Any_Document || job.method.stale == .Cancel && (job.path == path || job.unresolved == path) {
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
	report_from_client(change.server, change.path)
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
	trace.zone("server: run job", job.method.name)
	trace.begin_serving()
	defer trace.end_serving()
	server := job.server
	arena := job.arena
	context.allocator = virtual.arena_allocator(arena)
	resolve_path(job)
	response := request.run(&job.ctx, job.method, job.id, job.params, job.path)
	if job.ctx.needs_turn {
		if job.ctx.waits == .Turn {
			wait_for_turn(job)
		} else {
			wait_for_owner(job)
		}
		return
	}
	remove_job(&server.running, job)
	send(server, response)
	trace.note_since("server: answered after, µs", job.arrived)
	request.end(&job.ctx)
	if job.ctx.has_turn {
		give_turn_back(server, job.ctx.turn, job.path)
	}
	arenas.release(&server.messages, arena)
}

@(private)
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
document_in :: proc(server: ^Server, params: string) -> (uri, path, unresolved: string) {
	named: lsp.Text_Document_Params
	if !lsp.decode(params, &named) || named.text_document.uri == "" {
		return
	}
	uri = named.text_document.uri
	if document := find_exact_document(server, uri); document != nil {
		return uri, strings.clone(document.path), ""
	}
	given, is_file := workspace.path_from_uri(uri)
	if !is_file || given in server.state.documents {
		return uri, given, ""
	}
	return uri, "", given
}

@(private = "file")
resolve_path :: proc(job: ^Job) {
	if job.path != "" || job.unresolved == "" {
		return
	}
	canonical := workspace.canonical_path(job.unresolved)
	sync.guard(&job.server.running.mutex)
	job.path = canonical
}
