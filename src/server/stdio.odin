package server

import "../arenas"
import "../lsp"
import "../machine"
import "../request"
import "../service"
import "../threads"
import "../trace"
import "core:io"
import "core:mem/virtual"
import "core:os"

run_stdio :: proc(features: []request.Feature, services: []service.Service) -> (exit_code: int) {
	worker_count := clamp(os.get_processor_core_count(), 2, 16)
	end_on_signals()
	output: Standard_Output
	server := start({features, services, worker_count, {&output, write_frame}, machine.THIS, true, index_cache()})
	output.server = server
	return serve(server, standard_input())
}

@(private = "file")
index_cache :: proc() -> string {
	directory, error := os.user_cache_dir(context.allocator)
	if error != nil {
		return ""
	}
	joined, _ := os.join_path({directory, "ravenls", "index"}, context.allocator)
	return joined
}

serve :: proc(server: ^Server, input: Input) -> (exit_code: int) {
	reading := Reading{server, input.reader}
	reader := threads.start(&reading, read_frames)
	exit_code = wait(server)
	input.wake(input.data, reader)
	threads.destroy(reader)
	destroy(server)
	return
}

@(private = "file")
Reading :: struct {
	server: ^Server,
	source: io.Reader,
}

@(private = "file")
read_frames :: proc(reading: ^Reading) {
	threads.set_urgency(.Interactive)
	trace.name_thread("reader")
	server := reading.server
	reader := new(lsp.Frame_Reader)
	defer free(reader)
	lsp.init_frame_reader(reader, reading.source)
	for {
		length := lsp.read_frame_header(reader) or_break
		trace.zone("server: read message")
		arena := arenas.acquire(&server.messages)
		body, _ := make([]byte, length, virtual.arena_allocator(arena))
		if !lsp.read_frame_body(reader, body) {
			arenas.release(&server.messages, arena)
			break
		}
		deliver(&server.inbox, {arena = arena, body = string(body)})
	}
	close_inbox(&server.inbox)
}

@(private = "file")
Standard_Output :: struct {
	server:    ^Server,
	is_closed: bool,
}

@(private = "file")
write_frame :: proc(data: rawptr, body: string) {
	output := (^Standard_Output)(data)
	if output.is_closed {
		return
	}
	buffer: [64]byte
	header := lsp.write_frame_header(buffer[:], len(body))
	_, header_error := os.write_string(os.stdout, header)
	_, body_error := os.write_string(os.stdout, body)
	if header_error != nil || body_error != nil {
		output.is_closed = true
		close_inbox(&output.server.inbox)
	}
}
