package server

import "../arenas"
import "../machine"
import "../sema"
import "../threads"
import "../trace"
import "../workspace"
import "core:sync"
import "core:time"

@(private)
Watch :: struct {
	mutex:         sync.Mutex,
	wake:          sync.Cond,
	is_stopping:   bool,
	limits_change: sync.Mutex,
	limits:        machine.Limits,
	is_searching:  bool,
	settled:       machine.Settled,
	thread:        ^threads.Thread,
}

@(private)
start_watching :: proc(server: ^Server) {
	reading: machine.Reading
	if server.options.reader.read != nil {
		reading = read_machine(server)
	}
	adopt_limits(server, reading)
	if server.options.reader.read != nil {
		server.watch.thread = threads.start(server, watch_machine)
	}
}

@(private)
stop_watching :: proc(server: ^Server) {
	watch := &server.watch
	if watch.thread == nil {
		return
	}

	{
		sync.guard(&watch.mutex)
		watch.is_stopping = true
	}
	sync.signal(&watch.wake)
	threads.destroy(watch.thread)
	watch.thread = nil
}

@(private = "file")
watch_machine :: proc(server: ^Server) {
	context.allocator = server.allocator
	threads.set_urgency(.Requested)
	trace.name_thread("machine watcher")
	for !waits_for_stop(server) {
		before := server.watch.settled.pressure
		reading := read_machine(server)
		adopt_limits(server, reading)
		if reading.pressure > before {
			give_memory_back(server)
		} else if workspace.loaded_memory(&server.sources) > workspace.source_budget(&server.sources) {
			workspace.trim_sources(&server.sources)
		}
		free_all(context.temp_allocator)
	}
}

@(private = "file")
waits_for_stop :: proc(server: ^Server) -> bool {
	watch := &server.watch
	until := time.tick_add(time.tick_now(), server.options.reader.interval)
	sync.guard(&watch.mutex)
	for !watch.is_stopping {
		remaining := time.tick_diff(time.tick_now(), until)
		if remaining <= 0 {
			return false
		}
		sync.wait_with_timeout(&watch.wake, &watch.mutex, remaining)
	}
	return true
}

@(private = "file")
read_machine :: proc(server: ^Server) -> machine.Reading {
	trace.zone("server: read machine")
	reader := server.options.reader
	reading := reader.read(reader.data)
	reading.pressure = machine.settle(&server.watch.settled, reading.pressure, time.tick_now())
	return reading
}

@(private = "file")
adopt_limits :: proc(server: ^Server, reading: machine.Reading) {
	trace.zone("server: adopt limits")
	limits := machine.limits_for(reading.total_memory, reading.pressure)
	machine.update(&server.machine, limits, reading.power)
	watch := &server.watch
	sync.guard(&watch.limits_change)
	if limits == watch.limits {
		return
	}
	watch.limits = limits
	limit_files(server)
	sema.limit_cache(&server.semantics, limits.packages, limits.tables, limits.programs)
	arenas.keep_at_most(&server.files, uint(limits.spare))
}

@(private = "file")
give_memory_back :: proc(server: ^Server) {
	trace.zone("server: give memory back")
	sema.trim_cache(&server.semantics)
	workspace.trim_sources(&server.sources)
	arenas.give_back_free(&server.files)
	arenas.give_back_free(&server.messages)
	arenas.give_back_free(&server.indexes)
}

@(private)
note_search :: proc(server: ^Server, is_searching: bool) {
	sync.guard(&server.watch.limits_change)
	server.watch.is_searching = is_searching
	limit_files(server)
}

@(private = "file")
limit_files :: proc(server: ^Server) {
	limits := server.watch.limits
	workspace.limit_sources(&server.sources, limits.files_in_search if server.watch.is_searching else limits.files)
}
