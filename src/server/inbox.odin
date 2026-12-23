package server

import "../service"
import "core:mem/virtual"
import "core:sync"

Incoming :: struct {
	arena: ^virtual.Arena,
	body:  string,
	call:  Call,
}

Call :: struct {
	run:     proc(data: rawptr, owner: ^service.Owner),
	discard: proc(data: rawptr),
	data:    rawptr,
}

Inbox :: struct {
	mutex:     sync.Mutex,
	arrived:   sync.Cond,
	waiting:   [dynamic]Incoming,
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
	{
		sync.guard(&inbox.mutex)
		append(&inbox.waiting, incoming)
	}
	sync.signal(&inbox.arrived)
}

@(private)
close_inbox :: proc(inbox: ^Inbox) {
	{
		sync.guard(&inbox.mutex)
		inbox.is_closed = true
	}
	sync.signal(&inbox.arrived)
}

@(private)
discard_waiting_calls :: proc(inbox: ^Inbox) {
	sync.guard(&inbox.mutex)
	for &incoming in inbox.waiting {
		if incoming.call.run != nil {
			incoming.call.discard(incoming.call.data)
			incoming.call = {}
		}
	}
}

@(private)
is_empty :: proc(inbox: ^Inbox) -> bool {
	sync.guard(&inbox.mutex)
	return len(inbox.waiting) == 0
}

@(private)
take_all :: proc(inbox: ^Inbox, taken: ^[dynamic]Incoming) -> (ok: bool) {
	clear(taken)
	sync.guard(&inbox.mutex)
	for len(inbox.waiting) == 0 {
		if inbox.is_closed {
			return false
		}
		sync.wait(&inbox.arrived, &inbox.mutex)
	}
	inbox.waiting, taken^ = taken^, inbox.waiting
	return true
}
