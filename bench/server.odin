package bench

import "../src/lsp"
import "../src/machine"
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"

BINARY_VARIABLE :: "RAVENLS_BINARY"
DEFAULT_BINARY :: "bin/ravenls" + (".exe" when ODIN_OS == .Windows else "")
LONGEST_WAIT :: 30 * time.Second

Reply :: struct {
	asked, arrived: time.Tick,
	is_here:        bool,
	body:           string,
}

Published :: struct {
	version: int,
	arrived: time.Tick,
	body:    string,
}

Server :: struct {
	process:       os.Process,
	started:       time.Tick,
	input, output: ^os.File,
	reader:        ^thread.Thread,
	writing:       sync.Mutex,
	mutex:         sync.Mutex,
	news:          sync.Cond,
	replies:       map[i64]Reply,
	published:     map[string]Published,
	last_id:       i64,
	is_closed:     bool,
}

start_server :: proc(binary, pressure: string) -> ^Server {
	context.allocator = runtime.heap_allocator()
	server := new(Server)
	server.replies = make(map[i64]Reply)
	server.published = make(map[string]Published)
	child_input, own_input, input_error := os.pipe()
	own_output, child_output, output_error := os.pipe()
	fmt.assertf(input_error == nil && output_error == nil, "could not create pipes")
	keep_private(own_input)
	keep_private(own_output)
	inherited, _ := os.environ(context.temp_allocator)
	environment := make([dynamic]string, context.temp_allocator)
	for entry in inherited {
		if !strings.has_prefix(entry, machine.PRESSURE_VARIABLE + "=") {
			append(&environment, entry)
		}
	}
	append(&environment, fmt.tprintf("%s=%s", machine.PRESSURE_VARIABLE, pressure))
	server.started = time.tick_now()
	process, error := os.process_start({command = {binary}, env = environment[:], stdin = child_input, stdout = child_output, stderr = os.stderr})
	fmt.assertf(error == nil, "could not start %s: %v", binary, error)
	_ = os.close(child_input)
	_ = os.close(child_output)
	server.process = process
	server.input = own_input
	server.output = own_output
	server.reader = thread.create_and_start_with_poly_data(server, read_messages)
	return server
}

stop_server :: proc(server: ^Server) -> (exit_code: int) {
	context.allocator = runtime.heap_allocator()
	_, _ = wait_for_reply(server, ask(server, "shutdown", nil))
	tell(server, "exit", nil)
	_ = os.close(server.input)
	state, error := os.process_wait(server.process, LONGEST_WAIT)
	exit_code = state.exit_code
	if error != nil {
		_ = os.process_kill(server.process)
		_, _ = os.process_wait(server.process)
		exit_code = -1
	}
	thread.join(server.reader)
	thread.destroy(server.reader)
	_ = os.close(server.output)
	forget_replies(server)
	for uri, published in server.published {
		delete(uri)
		delete(published.body)
	}
	delete(server.published)
	delete(server.replies)
	free(server)
	return
}

ask :: proc(server: ^Server, method: string, params: any) -> (id: i64) {
	server.last_id += 1
	id = server.last_id
	body := lsp.encode_request(id, method, params, context.temp_allocator)
	{
		sync.guard(&server.mutex)
		server.replies[id] = {asked = time.tick_now()}
	}
	send(server, body)
	return
}

tell :: proc(server: ^Server, method: string, params: any) {
	send(server, lsp.encode_notification(method, params, context.temp_allocator))
}

wait_for_reply :: proc(server: ^Server, id: i64, timeout := LONGEST_WAIT) -> (reply: Reply, ok: bool) {
	deadline := time.tick_add(time.tick_now(), timeout)
	sync.guard(&server.mutex)
	for {
		reply = server.replies[id]
		if reply.is_here {
			return reply, true
		}
		remaining := time.tick_diff(time.tick_now(), deadline)
		if server.is_closed || remaining <= 0 {
			return
		}
		sync.wait_with_timeout(&server.news, &server.mutex, remaining)
	}
}

reply_so_far :: proc(server: ^Server, id: i64) -> Reply {
	sync.guard(&server.mutex)
	return server.replies[id]
}

wait_for_problems :: proc(server: ^Server, uri: string, version: int, wanted: string, is_shown: bool) -> (arrived: time.Tick, ok: bool) {
	deadline := time.tick_add(time.tick_now(), LONGEST_WAIT)
	sync.guard(&server.mutex)
	for {
		if published, has_any := server.published[uri]; has_any && published.version == version && strings.contains(published.body, wanted) == is_shown {
			return published.arrived, true
		}
		remaining := time.tick_diff(time.tick_now(), deadline)
		if server.is_closed || remaining <= 0 {
			return
		}
		sync.wait_with_timeout(&server.news, &server.mutex, remaining)
	}
}

forget_replies :: proc(server: ^Server) {
	sync.guard(&server.mutex)
	for id, reply in server.replies {
		if reply.is_here {
			delete(reply.body, runtime.heap_allocator())
			delete_key(&server.replies, id)
		}
	}
}

@(private = "file")
send :: proc(server: ^Server, body: string) {
	sync.guard(&server.writing)
	buffer: [64]byte
	_, _ = os.write_string(server.input, lsp.write_frame_header(buffer[:], len(body)))
	_, _ = os.write_string(server.input, body)
}

@(private = "file")
read_messages :: proc(server: ^Server) {
	context.allocator = runtime.heap_allocator()
	reader := new(lsp.Frame_Reader)
	defer free(reader)
	lsp.init_frame_reader(reader, os.to_reader(server.output))
	for {
		length := lsp.read_frame_header(reader) or_break
		body := make([]byte, length)
		if !lsp.read_frame_body(reader, body) {
			delete(body)
			break
		}
		receive(server, string(body), time.tick_now())
		free_all(context.temp_allocator)
	}
	sync.guard(&server.mutex)
	server.is_closed = true
	sync.broadcast(&server.news)
}

@(private = "file")
receive :: proc(server: ^Server, body: string, arrived: time.Tick) {
	if id, is_reply := id_of_reply(body); is_reply {
		sync.guard(&server.mutex)
		reply := &server.replies[id]
		if reply == nil {
			delete(body)
			return
		}
		reply.arrived, reply.is_here, reply.body = arrived, true, body
		sync.broadcast(&server.news)
		return
	}
	defer delete(body)
	message, problem := lsp.parse_message(body, context.temp_allocator)
	fmt.assertf(problem == nil, "the server sent an invalid message: %s", body)
	if message.kind == .Request {
		send(server, lsp.encode_result(message.id, nil, context.temp_allocator))
	}
	if message.method == "textDocument/publishDiagnostics" {
		params: lsp.Publish_Diagnostics_Params
		lsp.decode(message.params, &params, context.temp_allocator)
		sync.guard(&server.mutex)
		if previous, had_any := &server.published[params.uri]; had_any {
			delete(previous.body)
			previous^ = {params.version.? or_else -1, arrived, strings.clone(message.params)}
		} else {
			server.published[strings.clone(params.uri)] = {params.version.? or_else -1, arrived, strings.clone(message.params)}
		}
		sync.broadcast(&server.news)
	}
}

id_of_reply :: proc(body: string) -> (id: i64, is_reply: bool) {
	BEGINNING :: `{"jsonrpc":"2.0","id":`
	if !strings.has_prefix(body, BEGINNING) {
		return
	}
	digits := 0
	number, _ := strconv.parse_i64_of_base(body[len(BEGINNING):], 10, &digits)
	rest := body[len(BEGINNING) + digits:]
	return number, digits > 0 && (strings.has_prefix(rest, `,"result":`) || strings.has_prefix(rest, `,"error":`))
}
