package testkit

import "../../src/lsp"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"

RAVENLS := Binary{"RAVENLS_BINARY", "bin/ravenls" + EXECUTABLE_SUFFIX}
ECHO_SERVER := Binary{"ECHO_SERVER_BINARY", "bin/echo-server" + EXECUTABLE_SUFFIX}
EXECUTABLE_SUFFIX :: ".exe" when ODIN_OS == .Windows else ""
EXIT_TIMEOUT :: ANSWER_TIMEOUT

Binary :: struct {
	variable:     string,
	default_path: string,
}

@(private = "file")
Server_Process :: struct {
	client:        ^Client,
	process:       os.Process,
	input, output: ^os.File,
	reader:        ^thread.Thread,
	environment:   []string,
}

@(private = "file")
spawn_mutex: sync.Mutex

connect_to_binary :: proc(t: ^testing.T, files: []Project_File, which := RAVENLS, environment: []string = nil) -> ^Client {
	client := create_client(t, files)
	context.allocator = client.allocator
	binary := os.get_env(which.variable, client.allocator)
	if binary == "" {
		binary = which.default_path
	}
	binary, _ = os.get_absolute_path(binary, client.allocator)
	ignore_broken_pipes()
	fmt.assertf(os.exists(binary), "%s does not exist: build it first, or set %s", binary, which.variable)

	server := new(Server_Process)
	server.client = client
	server.environment = environment
	spawn(server, binary)
	server.reader = thread.create_and_start_with_poly_data(server, read_output)
	client.transport = {
		data  = server,
		send  = send_frame,
		close = close_process,
	}
	return client
}

send_bytes :: proc(client: ^Client, bytes: string) {
	server := (^Server_Process)(client.transport.data)
	_, _ = os.write_string(server.input, bytes)
}

process_id :: proc(client: ^Client) -> int {
	return (^Server_Process)(client.transport.data).process.pid
}

@(private = "file")
spawn :: proc(server: ^Server_Process, binary: string) {
	sync.guard(&spawn_mutex)
	child_input, own_input, input_error := os.pipe()
	own_output, child_output, output_error := os.pipe()
	fmt.assertf(input_error == nil && output_error == nil, "could not create pipes")
	keep_private_end(own_input)
	keep_private_end(own_output)
	process, error := os.process_start({command = {binary}, env = server.environment, stdin = child_input, stdout = child_output, stderr = os.stderr})
	fmt.assertf(error == nil, "could not start %s: %v", binary, error)
	_ = os.close(child_input)
	_ = os.close(child_output)
	server.process = process
	server.input = own_input
	server.output = own_output
}

@(private = "file")
send_frame :: proc(data: rawptr, body: string) {
	server := (^Server_Process)(data)
	buffer: [64]byte
	_, _ = os.write_string(server.input, lsp.write_frame_header(buffer[:], len(body)))
	_, _ = os.write_string(server.input, body)
}

@(private = "file")
read_output :: proc(server: ^Server_Process) {
	reader := new(lsp.Frame_Reader)
	defer free(reader)
	lsp.init_frame_reader(reader, os.to_reader(server.output))
	for {
		length := lsp.read_frame_header(reader) or_break
		body := make([]byte, length)
		defer delete(body)
		lsp.read_frame_body(reader, body) or_break
		receive_body(server.client, string(body))
	}
	mark_closed(server.client)
}

@(private = "file")
close_process :: proc(data: rawptr) -> (exit_code: int) {
	server := (^Server_Process)(data)
	_ = os.close(server.input)
	state, error := os.process_wait(server.process, EXIT_TIMEOUT)
	if error != nil {
		_ = os.process_kill(server.process)
		state, _ = os.process_wait(server.process)
		state.exit_code = -1
	}
	thread.join(server.reader)
	thread.destroy(server.reader)
	_ = os.close(server.output)
	return state.exit_code
}

start_with_environment :: proc(t: ^testing.T, environment: []string, source: string, suffix := "") -> ^Client {
	context.allocator = context.temp_allocator
	when ODIN_OS == .Windows {
		fmt.assertf(suffix == "", "extra arguments are not passed to the server on Windows")
		return start_server_with_environment(t, source, environment_with(environment), RAVENLS)
	} else {
		directory := create_directory(nil)
		defer remove_directory(directory)
		binary := os.get_env(RAVENLS.variable, context.allocator)
		if binary == "" {
			binary = RAVENLS.default_path
		}
		absolute, _ := os.get_absolute_path(binary, context.allocator)
		exports := make([dynamic]string, context.temp_allocator)
		for entry in environment {
			name, value, _ := strings.partition(entry, "=")
			append(&exports, fmt.tprintf("export %s='%s'", name, value))
		}
		write_file(directory, "ravenls", fmt.tprintf("#!/bin/sh\n%s\nexec /usr/bin/perl -e '$SIG{{PIPE}} = \"DEFAULT\"; exec @ARGV' '%s' %s\n", strings.join(exports[:], "\n", context.temp_allocator), absolute, suffix))
		wrapper := path_in(directory, "ravenls")
		_ = os.change_mode(wrapper, os.Permissions_All)
		return start_server(t, source, {"", wrapper})
	}
}

@(private = "file")
environment_with :: proc(overrides: []string) -> []string {
	inherited, _ := os.environ(context.temp_allocator)
	result := make([dynamic]string, context.temp_allocator)
	for entry in inherited {
		name, _, _ := strings.partition(entry, "=")
		if !is_overridden(name, overrides) {
			append(&result, entry)
		}
	}
	append(&result, ..overrides)
	return result[:]
}

@(private = "file")
is_overridden :: proc(name: string, overrides: []string) -> bool {
	for entry in overrides {
		override, _, _ := strings.partition(entry, "=")
		if strings.equal_fold(name, override) {
			return true
		}
	}
	return false
}
