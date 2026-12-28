package server

import "../service"
import "../trace"
import "core:mem/virtual"
import "core:sync"

Incoming :: struct {
	arena:   ^virtual.Arena,
	body:    string,
	call:    Call,
	arrived: trace.Moment,
}

Call :: struct {
	run:     proc(data: rawptr, owner: ^service.Owner),
	discard: proc(data: rawptr),
	data:    rawptr,
}

@(private = "file")
MAX_WAITING_BYTES :: 64 << 20

Inbox :: struct {
	mutex:     sync.Mutex,
	arrived:   sync.Cond,
	taken:     sync.Cond,
	waiting:   [dynamic]Incoming,
	bytes:     int,
	is_closed: bool,
}

@(private)
init_inbox :: proc(inbox: ^Inbox) {
	inbox.waiting = make([dynamic]Incoming, 0, 64)
}

@(private)
destroy_inbox :: proc(inbox: ^Inbox) {
	delete(inbox.waiting)
}

@(private)
deliver :: proc(inbox: ^Inbox, incoming: Incoming) {
	incoming := incoming
	incoming.arrived = trace.now()
	{
		sync.guard(&inbox.mutex)
		append(&inbox.waiting, incoming)
		inbox.bytes += len(incoming.body)
	}
	sync.signal(&inbox.arrived)
}

@(private)
wait_for_room :: proc(inbox: ^Inbox) {
	sync.guard(&inbox.mutex)
	for inbox.bytes > MAX_WAITING_BYTES && !inbox.is_closed {
		trace.zone("server: wait for the owner")
		sync.wait(&inbox.taken, &inbox.mutex)
	}
}

@(private)
close_inbox :: proc(inbox: ^Inbox) {
	{
		sync.guard(&inbox.mutex)
		inbox.is_closed = true
	}
	sync.signal(&inbox.arrived)
	sync.broadcast(&inbox.taken)
}

@(private)
is_empty :: proc(inbox: ^Inbox) -> bool {
	sync.guard(&inbox.mutex)
	return len(inbox.waiting) == 0
}

@(private)
take_all :: proc(inbox: ^Inbox, taken: ^[dynamic]Incoming, is_expecting := false) -> (ok: bool) {
	clear(taken)
	sync.guard(&inbox.mutex)
	for len(inbox.waiting) == 0 {
		if inbox.is_closed && !is_expecting {
			return false
		}
		trace.zone("idle")
		sync.wait(&inbox.arrived, &inbox.mutex)
	}
	hand_over(inbox, taken)
	return true
}

@(private)
take_waiting :: proc(inbox: ^Inbox, taken: ^[dynamic]Incoming) -> (any_taken: bool) {
	clear(taken)
	sync.guard(&inbox.mutex)
	hand_over(inbox, taken)
	return len(taken) > 0
}

@(private = "file")
hand_over :: proc(inbox: ^Inbox, taken: ^[dynamic]Incoming) {
	inbox.waiting, taken^ = taken^, inbox.waiting
	inbox.bytes = 0
	sync.broadcast(&inbox.taken)
}
