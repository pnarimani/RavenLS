package server

import "../arenas"
import "../lsp"
import "../request"
import "../syntax"
import "../tasks"
import "../workspace"
import "base:runtime"
import "core:mem/virtual"
import "core:sync"
import "core:thread"

VERSION :: "0.1.0"

MESSAGE_ARENA_LIMITS :: arenas.Limits {
	reserve    = 1 << 30,
	keep_bytes = 256 << 10,
	max_free   = 16,
}

Output :: struct {
	data:  rawptr,
	write: proc(data: rawptr, body: string),
}

Options :: struct {
	features:     []request.Feature,
	worker_count: int,
	output:       Output,
}

Server :: struct {
	options:      Options,
	allocator:    runtime.Allocator,
	methods:      map[string]request.Method,
	files:        arenas.Pool,
	messages:     arenas.Pool,
	sources:      workspace.Sources,
	workers:      tasks.Pool,
	inbox:        Inbox,
	output_mutex: sync.Mutex,
	running:      Running_Requests,
	owner:        ^thread.Thread,
	state:        State,
}

start :: proc(options: Options, allocator := context.allocator) -> ^Server {
	context.allocator = allocator
	server := new(Server)
	server.options = options
	server.allocator = allocator
	for feature in options.features {
		for method in feature.methods {
			server.methods[method.name] = method
		}
	}
	arenas.init(&server.files, syntax.ARENA_LIMITS)
	arenas.init(&server.messages, MESSAGE_ARENA_LIMITS)
	workspace.init_sources(&server.sources, &server.files)
	tasks.start(&server.workers, options.worker_count)
	init_inbox(&server.inbox)
	server.running.jobs = make([dynamic]^Job)
	init_state(server)
	server.owner = thread.create_and_start_with_poly_data(server, own_state)
	return server
}

post :: proc(server: ^Server, body: string) {
	arena := arenas.acquire(&server.messages)
	content := make([]byte, len(body), virtual.arena_allocator(arena))
	copy(content, body)
	deliver(&server.inbox, {arena, string(content)})
}

stop :: proc(server: ^Server) -> (exit_code: int) {
	close_inbox(&server.inbox)
	return wait(server)
}

wait :: proc(server: ^Server) -> (exit_code: int) {
	thread.join(server.owner)
	return server.state.exit_code
}

destroy :: proc(server: ^Server) {
	context.allocator = server.allocator
	thread.destroy(server.owner)
	for message in server.inbox.waiting {
		arenas.release(&server.messages, message.arena)
	}
	destroy_inbox(&server.inbox)
	delete(server.running.jobs)
	delete(server.methods)
	arenas.destroy(&server.messages)
	arenas.destroy(&server.files)
	free(server)
}

finish :: proc(server: ^Server) -> (exit_code: int) {
	exit_code = stop(server)
	destroy(server)
	return
}

@(private)
send :: proc(server: ^Server, body: string) {
	sync.guard(&server.output_mutex)
	server.options.output.write(server.options.output.data, body)
}

@(private)
show_message :: proc(server: ^Server, type: lsp.Message_Type, message: string) {
	send(server, lsp.encode_notification("window/showMessage", lsp.Show_Message_Params{type, message}, context.temp_allocator))
}
