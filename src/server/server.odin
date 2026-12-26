package server

import "../arenas"
import "../index"
import "../lsp"
import "../machine"
import "../request"
import "../sema"
import "../service"
import "../syntax"
import "../tasks"
import "../threads"
import "../trace"
import "../workspace"
import "base:runtime"
import "core:mem/virtual"
import "core:slice"
import "core:sync"

VERSION :: "0.1.0"

MESSAGE_ARENA_LIMITS :: arenas.Limits {
	kind       = .Growing,
	reserve    = 64 << 10,
	keep_bytes = 256 << 10,
	max_free   = 64,
}

Output :: struct {
	data:  rawptr,
	write: proc(data: rawptr, body: string),
}

Options :: struct {
	features:     []request.Feature,
	services:     []service.Service,
	worker_count: int,
	output:       Output,
	reader:       machine.Reader,
}

Server :: struct {
	options:      Options,
	allocator:    runtime.Allocator,
	providers:    request.Providers,
	files:        arenas.Pool,
	messages:     arenas.Pool,
	listings:     arenas.Pool,
	indexes:      arenas.Pool,
	sources:      workspace.Sources,
	semantics:    sema.Cache,
	machine:      machine.State,
	watch:        Watch,
	host:         service.Host,
	services:     []Running_Service,
	workers:      tasks.Pool,
	inbox:        Inbox,
	output_mutex: sync.Mutex,
	running:      Running_Requests,
	turns:        [request.Turn]Line,
	results:      request.Token_Results,
	owner:        ^threads.Thread,
	state:        State,
}

start :: proc(options: Options, allocator := context.allocator) -> ^Server {
	trace.zone("server: start")
	context.allocator = allocator
	server := new(Server)
	server.options = options
	server.options.features = nil
	server.options.services = slice.clone(options.services)
	server.allocator = allocator
	problem: string
	server.providers, problem = request.collect_providers(options.features)
	assert(problem == "", problem)
	arenas.init(&server.files, syntax.ARENA_LIMITS)
	arenas.init(&server.messages, MESSAGE_ARENA_LIMITS)
	arenas.init(&server.listings, workspace.LISTINGS_ARENA_LIMITS)
	arenas.init(&server.indexes, index.ARENA_LIMITS)
	workspace.init_sources(&server.sources, &server.files)
	sema.init_cache(&server.semantics)
	start_watching(server)
	tasks.start(&server.workers, options.worker_count)
	init_inbox(&server.inbox)
	server.running.jobs = make([dynamic]^Job)
	for &line in server.turns {
		line.waiting = make([dynamic]^Job)
	}
	request.init_token_results(&server.results)
	init_state(server)
	init_host(server)
	server.owner = threads.start(server, own_state)
	return server
}

post :: proc(server: ^Server, body: string) {
	arena := arenas.acquire(&server.messages)
	content := make([]byte, len(body), virtual.arena_allocator(arena))
	copy(content, body)
	deliver(&server.inbox, {arena = arena, body = string(content)})
}

stop :: proc(server: ^Server) -> (exit_code: int) {
	close_inbox(&server.inbox)
	return wait(server)
}

wait :: proc(server: ^Server) -> (exit_code: int) {
	threads.join(server.owner)
	return server.state.exit_code
}

destroy :: proc(server: ^Server) {
	context.allocator = server.allocator
	threads.destroy(server.owner)
	for message in server.inbox.waiting {
		arenas.release(&server.messages, message.arena)
	}
	destroy_inbox(&server.inbox)
	delete(server.running.jobs)
	for line in server.turns {
		delete(line.waiting)
	}
	request.destroy_token_results(&server.results)
	request.destroy_providers(server.providers)
	delete(server.options.services)
	arenas.destroy(&server.messages)
	arenas.destroy(&server.listings)
	arenas.destroy(&server.indexes)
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
	trace.zone("server: send")
	sync.guard(&server.output_mutex)
	server.options.output.write(server.options.output.data, body)
}

@(private)
show_message :: proc(server: ^Server, type: lsp.Message_Type, message: string) {
	send(server, lsp.encode_notification("window/showMessage", lsp.Show_Message_Params{type, message}, context.temp_allocator))
}
