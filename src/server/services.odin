package server

import "../cancellation"
import "../coroutines"
import "../index"
import "../machine"
import "../lsp"
import "../sema"
import "../service"
import "../snapshot"
import "../syntax"
import "../tasks"
import "../text"
import "../threads"
import "../trace"
import "base:runtime"
import "core:strings"

@(private)
Running_Service :: struct {
	using contract: service.Service,
	data:           rawptr,
}

@(private)
Background_Work :: struct {
	server:  ^Server,
	run:     proc(data: rawptr, stop: ^cancellation.Token),
	discard: proc(data: rawptr),
	data:    rawptr,
}

@(private)
init_host :: proc(server: ^Server) {
	server.host = {
		client = &server.state.client,
		allocator = server.allocator,
		index_pool = &server.indexes,
		cache_directory = server.options.index_cache,
		machine = &server.machine,
		server = server,
		procedures = {coroutine_problems = find_coroutine_problems, inactive_code = find_inactive_code, submit = submit_background_work, submit_urgent = submit_urgent_work, notify = notify_client, request = request_of_client, post_to_owner = post_call},
	}
}

@(private)
owner_of :: proc(server: ^Server) -> service.Owner {
	return {
		server = server,
		procedures = {
			current_view = proc(owner: ^service.Owner) -> ^snapshot.View {
				return current_view((^Server)(owner.server))
			},
			publish_index = proc(owner: ^service.Owner, new_index: ^index.Snapshot) {
				state := &(^Server)(owner.server).state
				if state.index != nil {
					index.release(state.index)
				}
				state.index = new_index
				machine.set_used(&(^Server)(owner.server).machine.account, .Index, index.memory_of(new_index))
				drop_view(state)
				tell_index_changed((^Server)(owner.server))
			},
		},
	}
}

@(private)
start_services :: proc(server: ^Server) {
	context.allocator = server.allocator
	server.services = make([]Running_Service, len(server.options.services))
	for contract, i in server.options.services {
		trace.zone("server: start service", contract.name)
		server.services[i] = {contract, contract.start(&server.host)}
	}
	tell_settings_changed(server)
}

@(private)
stop_services :: proc(server: ^Server) {
	for running in server.services {
		running.stop(running.data)
	}
	delete(server.services)
	server.services = nil
}

@(private)
tell_settings_changed :: proc(server: ^Server) {
	owner := owner_of(server)
	for running in server.services {
		if running.settings_changed != nil {
			trace.zone("service: settings changed", running.name)
			running.settings_changed(running.data, &owner, server.state.settings)
		}
	}
}

@(private)
tell_document_changed :: proc(server: ^Server, file: ^syntax.File) {
	owner := owner_of(server)
	for running in server.services {
		if running.document_changed != nil {
			trace.zone("service: document changed", running.name)
			running.document_changed(running.data, &owner, file)
		}
	}
}

@(private)
tell_document_saved :: proc(server: ^Server, file: ^syntax.File) {
	owner := owner_of(server)
	for running in server.services {
		if running.document_saved != nil {
			trace.zone("service: document saved", running.name)
			running.document_saved(running.data, &owner, file)
		}
	}
}

@(private)
tell_files_changed :: proc(server: ^Server, paths: []string) {
	owner := owner_of(server)
	for running in server.services {
		if running.files_changed != nil {
			trace.zone("service: files changed", running.name)
			running.files_changed(running.data, &owner, paths)
		}
	}
}

@(private)
tell_disk_advanced :: proc(server: ^Server) {
	owner := owner_of(server)
	for running in server.services {
		if running.disk_advanced != nil {
			trace.zone("service: disk advanced", running.name)
			running.disk_advanced(running.data, &owner)
		}
	}
}

@(private)
is_any_service_busy :: proc(server: ^Server) -> bool {
	for running in server.services {
		if running.is_busy != nil && running.is_busy(running.data) {
			return true
		}
	}
	return false
}

@(private = "file")
tell_index_changed :: proc(server: ^Server) {
	owner := owner_of(server)
	for running in server.services {
		if running.index_changed != nil {
			trace.zone("service: index changed", running.name)
			running.index_changed(running.data, &owner)
		}
	}
}

@(private = "file")
find_coroutine_problems :: proc(host: ^service.Host, view: ^snapshot.View, path: string, stop: ^cancellation.Token, allocator: runtime.Allocator) -> (found: service.Coroutine_Problems) {
	trace.zone("server: find coroutine problems", path)
	server := (^Server)(host.server)
	context.allocator = context.temp_allocator
	files := snapshot.begin_files(view)
	defer snapshot.end_files(&files)
	file := snapshot.hold_file(&files, path)
	if file == nil {
		return
	}
	found.file = file.id
	reach := coroutines.reach_of(view.index)
	if len(reach.libraries) == 0 {
		return
	}
	session := new(sema.Session)
	session^ = sema.begin(&files, &server.semantics, stop)
	defer sema.end(session)
	findings := coroutines.find(session, file, reach)
	if cancellation.is_cancelled(stop) {
		return {}
	}
	found.problems = make([]service.Coroutine_Problem, len(findings), allocator)
	for finding, i in findings {
		problem := &found.problems[i]
		problem^ = {
			span    = {finding.start, finding.end},
			message = strings.clone(finding.message, allocator),
			is_hint = finding.is_hint,
			causes  = make([]service.Coroutine_Cause, len(finding.causes), allocator),
		}
		for cause, k in finding.causes {
			holder := snapshot.hold_file(&files, cause.path)
			if holder == nil {
				continue
			}
			problem.causes[k] = {
				span     = {cause.start, cause.end},
				path     = strings.clone(cause.path, allocator),
				version  = holder.id,
				location = {strings.clone(holder.uri, allocator), text.range_at(holder.text, holder.lines, cause.start, cause.end, host.client.encoding)},
				message  = strings.clone(cause.message, allocator),
			}
		}
	}
	return
}

@(private = "file")
find_inactive_code :: proc(host: ^service.Host, view: ^snapshot.View, path: string, stop: ^cancellation.Token, allocator: runtime.Allocator) -> (inactive: service.Inactive_Code) {
	trace.zone("server: find inactive code", path)
	server := (^Server)(host.server)
	files := snapshot.begin_files(view)
	defer snapshot.end_files(&files)
	file := snapshot.hold_file(&files, path)
	if file == nil {
		return
	}
	session := new(sema.Session, context.temp_allocator)
	session^ = sema.begin(&files, &server.semantics, stop)
	defer sema.end(session)
	spans, lingering := sema.inactive_code(session, file, context.temp_allocator)
	for i in 1 ..< view.settings.project_count {
		if len(spans) == 0 && len(lingering) == 0 {
			break
		}
		also_spans, also_lingering := inactive_code_of_profile(server, view, i, file, stop)
		kept := dead_in_both(lingering, also_spans)
		append(&kept, ..dead_in_both(lingering, also_lingering)[:])
		append(&kept, ..dead_in_both(spans, also_lingering)[:])
		both := dead_in_both(spans, also_spans)
		spans, lingering = both[:], kept[:]
	}
	return {file.id, service_spans(spans, allocator), service_spans(lingering, allocator)}
}

@(private = "file")
inactive_code_of_profile :: proc(server: ^Server, view: ^snapshot.View, configuration: int, file: ^syntax.File, stop: ^cancellation.Token) -> (spans, lingering: []sema.Span) {
	profile := snapshot.reconfigured(view, configuration)
	defer snapshot.release(profile)
	files := snapshot.begin_files(profile)
	defer snapshot.end_files(&files)
	session := new(sema.Session, context.temp_allocator)
	session^ = sema.begin(&files, &server.semantics, stop)
	defer sema.end(session)
	return sema.inactive_code(session, file, context.temp_allocator)
}

@(private = "file")
dead_in_both :: proc(first, second: []sema.Span) -> [dynamic]sema.Span {
	overlaps := make([dynamic]sema.Span, context.temp_allocator)
	for a in first {
		for b in second {
			if start, end := max(a.start, b.start), min(a.end, b.end); start < end {
				append(&overlaps, sema.Span{start, end})
			}
		}
	}
	return overlaps
}

@(private = "file")
service_spans :: proc(spans: []$Span, allocator: runtime.Allocator) -> []service.Span {
	copied := make([]service.Span, len(spans), allocator)
	for span, i in spans {
		copied[i] = {span.start, span.end}
	}
	return copied
}

@(private = "file")
submit_background_work :: proc(host: ^service.Host, run: proc(data: rawptr, stop: ^cancellation.Token), data: rawptr, discard: proc(data: rawptr)) {
	submit_urgent_work(host, run, data, discard, .Background)
}

@(private = "file")
submit_urgent_work :: proc(host: ^service.Host, run: proc(data: rawptr, stop: ^cancellation.Token), data: rawptr, discard: proc(data: rawptr), urgency: threads.Urgency) {
	server := (^Server)(host.server)
	work := new(Background_Work, server.allocator)
	work^ = {server, run, discard, data}
	tasks.submit(&server.workers, .Background, run_background_work, work, discard_background_work, urgency)
}

@(private = "file")
run_background_work :: proc(data: rawptr) {
	trace.zone("server: background work")
	work := (^Background_Work)(data)
	server := work.server
	context.allocator = server.allocator
	work.run(work.data, &server.workers.stop_signal)
	free(work, server.allocator)
}

@(private = "file")
discard_background_work :: proc(data: rawptr) {
	work := (^Background_Work)(data)
	server := work.server
	work.discard(work.data)
	free(work, server.allocator)
}

@(private = "file")
notify_client :: proc(host: ^service.Host, method: string, params: any) {
	replaces: string
	if published, is_diagnostics := params.(lsp.Publish_Diagnostics_Params); is_diagnostics {
		replaces = published.uri
	}
	send((^Server)(host.server), lsp.encode_notification(method, params, context.temp_allocator), replaces)
}

@(private = "file")
request_of_client :: proc(host: ^service.Host, id, method: string) {
	send((^Server)(host.server), lsp.encode_request(id, method, nil, context.temp_allocator))
}

@(private = "file")
post_call :: proc(host: ^service.Host, run: proc(data: rawptr, owner: ^service.Owner), data: rawptr, discard: proc(data: rawptr)) {
	deliver(&(^Server)(host.server).inbox, {call = {run, discard, data}})
}
