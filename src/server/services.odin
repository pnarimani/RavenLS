package server

import "../cancellation"
import "../coroutines"
import "../pointer_parameters"
import "core:mem/virtual"
import "../request"
import "../usages"
import "../index"
import "../lsp"
import "../sema"
import "../service"
import "../snapshot"
import "../syntax"
import "../tasks"
import "../text"
import "../threads"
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
		machine = &server.machine,
		server = server,
		procedures = {warnings = find_warnings, inactive_code = find_inactive_code, submit = submit_background_work, submit_urgent = submit_urgent_work, notify = notify_client, request = request_of_client, post_to_owner = post_call},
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
			running.settings_changed(running.data, &owner, server.state.settings)
		}
	}
}

@(private)
tell_document_changed :: proc(server: ^Server, file: ^syntax.File) {
	owner := owner_of(server)
	for running in server.services {
		if running.document_changed != nil {
			running.document_changed(running.data, &owner, file)
		}
	}
}

@(private)
tell_document_saved :: proc(server: ^Server, file: ^syntax.File) {
	owner := owner_of(server)
	for running in server.services {
		if running.document_saved != nil {
			running.document_saved(running.data, &owner, file)
		}
	}
}

@(private)
tell_file_changed :: proc(server: ^Server, path: string) {
	owner := owner_of(server)
	for running in server.services {
		if running.file_changed != nil {
			running.file_changed(running.data, &owner, path)
		}
	}
}

@(private = "file")
tell_index_changed :: proc(server: ^Server) {
	owner := owner_of(server)
	for running in server.services {
		if running.index_changed != nil {
			running.index_changed(running.data, &owner)
		}
	}
}

@(private = "file")
find_warnings :: proc(host: ^service.Host, view: ^snapshot.View, path: string, stop: ^cancellation.Token, allocator: runtime.Allocator) -> (found: service.Warnings) {
	server := (^Server)(host.server)
	context.allocator = context.temp_allocator
	files := snapshot.begin_files(view)
	defer snapshot.end_files(&files)
	file := snapshot.hold_file(&files, path)
	if file == nil {
		return
	}
	found.file = file.id
	problems := make([dynamic]service.Warning, allocator)
	if view.settings.warns_about_coroutines {
		add_coroutine_mistakes(server, &files, view, file, stop, host.client.encoding, &problems, allocator)
	}
	if view.settings.warns_readonly_pointers {
		add_readonly_pointers(server, view, path, stop, &problems, allocator)
	}
	if cancellation.is_cancelled(stop) {
		return {}
	}
	found.problems = problems[:]
	return
}

@(private = "file")
add_coroutine_mistakes :: proc(server: ^Server, files: ^snapshot.Request_Files, view: ^snapshot.View, file: ^syntax.File, stop: ^cancellation.Token, encoding: text.Encoding, problems: ^[dynamic]service.Warning, allocator: runtime.Allocator) {
	reach := coroutines.reach_of(view.index)
	if len(reach.libraries) == 0 {
		return
	}
	session := new(sema.Session)
	session^ = sema.begin(files, &server.semantics, stop)
	defer sema.end(session)
	findings := coroutines.find(session, file, reach)
	if cancellation.is_cancelled(stop) {
		return
	}
	for finding in findings {
		problem := service.Warning {
			span    = {finding.start, finding.end},
			message = strings.clone(finding.message, allocator),
			is_hint = finding.is_hint,
			causes  = make([]service.Warning_Cause, len(finding.causes), allocator),
		}
		for cause, k in finding.causes {
			holder := snapshot.hold_file(files, cause.path)
			if holder == nil {
				continue
			}
			problem.causes[k] = {
				span     = {cause.start, cause.end},
				path     = strings.clone(cause.path, allocator),
				version  = holder.id,
				location = {strings.clone(holder.uri, allocator), text.range_at(holder.text, holder.lines, cause.start, cause.end, encoding)},
				message  = strings.clone(cause.message, allocator),
			}
		}
		append(problems, problem)
	}
}

@(private = "file")
add_readonly_pointers :: proc(server: ^Server, view: ^snapshot.View, path: string, stop: ^cancellation.Token, problems: ^[dynamic]service.Warning, allocator: runtime.Allocator) {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	shared: request.Shared
	ctx: request.Context
	request.begin(&ctx, &shared, &server.state.client, snapshot.retain(view), &server.semantics, &server.providers)
	defer request.end(&ctx)
	file := request.file_at(&ctx, path)
	if file == nil {
		return
	}
	search: usages.Search
	usages.begin(&search, &ctx)
	defer usages.end(&search)
	for finding in pointer_parameters.find(&search, file, stop = stop) {
		append(problems, service.Warning{span = {finding.start, finding.end}, message = strings.clone(finding.message, allocator)})
	}
}

@(private = "file")
find_inactive_code :: proc(host: ^service.Host, view: ^snapshot.View, path: string, stop: ^cancellation.Token, allocator: runtime.Allocator) -> (inactive: service.Inactive_Code) {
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
	send((^Server)(host.server), lsp.encode_notification(method, params, context.temp_allocator))
}

@(private = "file")
request_of_client :: proc(host: ^service.Host, id, method: string) {
	send((^Server)(host.server), lsp.encode_request(id, method, nil, context.temp_allocator))
}

@(private = "file")
post_call :: proc(host: ^service.Host, run: proc(data: rawptr, owner: ^service.Owner), data: rawptr, discard: proc(data: rawptr)) {
	deliver(&(^Server)(host.server).inbox, {call = {run, discard, data}})
}
