package server

import "../arenas"
import "../lsp"
import "../request"
import "../service"
import "../threads"
import "core:mem/virtual"
import "core:os"

run_stdio :: proc(features: []request.Feature, services: []service.Service) -> (exit_code: int) {
	worker_count := clamp(os.get_processor_core_count(), 2, 16)
	server := start({features, services, worker_count, {os.stdout, write_frame}})
	reader := threads.start(server, read_frames)
	exit_code = wait(server)
	if threads.is_done(reader) {
		threads.destroy(reader)
		destroy(server)
	}
	return
}

@(private = "file")
read_frames :: proc(server: ^Server) {
	threads.set_urgency(.Interactive)
	reader := new(lsp.Frame_Reader)
	defer free(reader)
	lsp.init_frame_reader(reader, os.to_reader(os.stdin))
	for {
		length := lsp.read_frame_header(reader) or_break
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
write_frame :: proc(data: rawptr, body: string) {
	output := (^os.File)(data)
	buffer: [64]byte
	header := lsp.write_frame_header(buffer[:], len(body))
	_, _ = os.write_string(output, header)
	_, _ = os.write_string(output, body)
}
