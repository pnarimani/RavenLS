package server

import "../threads"
import "../trace"
import "core:strings"
import "core:sync"

@(private)
Outgoing :: struct {
	body:     string,
	replaces: string,
}

@(private)
Outbox :: struct {
	mutex:     sync.Mutex,
	arrived:   sync.Cond,
	waiting:   [dynamic]Outgoing,
	is_closed: bool,
	writer:    ^threads.Thread,
}

@(private)
start_writer :: proc(server: ^Server) {
	server.outbox.waiting = make([dynamic]Outgoing, server.allocator)
	server.outbox.writer = threads.start(server, write_messages)
}

@(private)
send :: proc(server: ^Server, body: string, replaces := "") {
	trace.zone("server: send")
	outbox := &server.outbox
	outgoing := Outgoing{strings.clone(body, server.allocator), strings.clone(replaces, server.allocator)}
	{
		sync.guard(&outbox.mutex)
		if replaces != "" {
			for waiting, i in outbox.waiting {
				if waiting.replaces == replaces {
					destroy_outgoing(server, waiting)
					ordered_remove(&outbox.waiting, i)
					break
				}
			}
		}
		append(&outbox.waiting, outgoing)
	}
	sync.signal(&outbox.arrived)
}

@(private)
finish_writing :: proc(server: ^Server) {
	outbox := &server.outbox
	{
		sync.guard(&outbox.mutex)
		outbox.is_closed = true
	}
	sync.signal(&outbox.arrived)
	threads.join(outbox.writer)
}

@(private)
destroy_outbox :: proc(server: ^Server) {
	threads.destroy(server.outbox.writer)
	delete(server.outbox.waiting)
}

@(private = "file")
destroy_outgoing :: proc(server: ^Server, outgoing: Outgoing) {
	delete(outgoing.body, server.allocator)
	delete(outgoing.replaces, server.allocator)
}

@(private = "file")
next_to_write :: proc(outbox: ^Outbox) -> (next: Outgoing, ok: bool) {
	sync.guard(&outbox.mutex)
	for len(outbox.waiting) == 0 {
		if outbox.is_closed {
			return
		}
		trace.zone("idle")
		sync.wait(&outbox.arrived, &outbox.mutex)
	}
	return pop_front(&outbox.waiting), true
}

@(private = "file")
write_messages :: proc(server: ^Server) {
	context.allocator = server.allocator
	threads.set_urgency(.Interactive)
	trace.name_thread("writer")
	for {
		next := next_to_write(&server.outbox) or_break
		trace.zone("server: write")
		server.options.output.write(server.options.output.data, next.body)
		destroy_outgoing(server, next)
		free_all(context.temp_allocator)
	}
}
