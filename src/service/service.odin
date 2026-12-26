package service

import "../arenas"
import "../cancellation"
import "../index"
import "../lsp"
import "../machine"
import "../snapshot"
import "../syntax"
import "../threads"
import "../workspace"
import "base:runtime"

Service :: struct {
	name:             string,
	start:            proc(host: ^Host) -> rawptr,
	settings_changed: proc(service: rawptr, owner: ^Owner, settings: ^workspace.Settings),
	document_changed: proc(service: rawptr, owner: ^Owner, file: ^syntax.File),
	document_saved:   proc(service: rawptr, owner: ^Owner, file: ^syntax.File),
	file_changed:     proc(service: rawptr, owner: ^Owner, path: string),
	index_changed:    proc(service: rawptr, owner: ^Owner),
	platform_wanted:  proc(service: rawptr, owner: ^Owner, configuration: int),
	stop:             proc(service: rawptr),
}

Host :: struct {
	client:     ^lsp.Client,
	allocator:  runtime.Allocator,
	index_pool: ^arenas.Pool,
	machine:    ^machine.State,
	server:     rawptr,
	procedures: Host_Procedures,
}

Span :: struct {
	start, end: int,
}

Inactive_Code :: struct {
	file:      syntax.File_Id,
	spans:     []Span,
	lingering: []Span,
}

Coroutine_Cause :: struct {
	using span: Span,
	path:       string,
	version:    syntax.File_Id,
	location:   lsp.Location,
	message:    string,
}

Coroutine_Problem :: struct {
	using span: Span,
	message:    string,
	is_hint:    bool,
	causes:     []Coroutine_Cause,
}

Coroutine_Problems :: struct {
	file:     syntax.File_Id,
	problems: []Coroutine_Problem,
}

Host_Procedures :: struct {
	coroutine_problems: proc(host: ^Host, view: ^snapshot.View, path: string, stop: ^cancellation.Token, allocator: runtime.Allocator) -> Coroutine_Problems,
	inactive_code:      proc(host: ^Host, view: ^snapshot.View, path: string, stop: ^cancellation.Token, allocator: runtime.Allocator) -> Inactive_Code,
	submit:             proc(host: ^Host, run: proc(data: rawptr, stop: ^cancellation.Token), data: rawptr, discard: proc(data: rawptr)),
	submit_urgent:      proc(host: ^Host, run: proc(data: rawptr, stop: ^cancellation.Token), data: rawptr, discard: proc(data: rawptr), urgency: threads.Urgency),
	notify:             proc(host: ^Host, method: string, params: any),
	request:            proc(host: ^Host, id, method: string),
	post_to_owner:      proc(host: ^Host, run: proc(data: rawptr, owner: ^Owner), data: rawptr, discard: proc(data: rawptr)),
}

Owner :: struct {
	server:     rawptr,
	procedures: Owner_Procedures,
}

Owner_Procedures :: struct {
	current_view:  proc(owner: ^Owner) -> ^snapshot.View,
	publish_index: proc(owner: ^Owner, new_index: ^index.Snapshot),
	publish_platforms: proc(owner: ^Owner, platforms: []snapshot.Platform, pending: int),
}

inactive_code :: proc(host: ^Host, view: ^snapshot.View, path: string, stop: ^cancellation.Token, allocator := context.allocator) -> Inactive_Code {
	return host.procedures.inactive_code(host, view, path, stop, allocator)
}

coroutine_problems :: proc(host: ^Host, view: ^snapshot.View, path: string, stop: ^cancellation.Token, allocator := context.allocator) -> Coroutine_Problems {
	if host.procedures.coroutine_problems == nil {
		return {}
	}
	return host.procedures.coroutine_problems(host, view, path, stop, allocator)
}

submit :: proc(host: ^Host, run: proc(data: ^$T, stop: ^cancellation.Token), data: ^T, discard: proc(data: ^T), urgency := threads.Urgency.Background) {
	assert(discard != nil, "background work needs a discard procedure")
	if urgency == .Background {
		host.procedures.submit(host, auto_cast run, data, auto_cast discard)
	} else {
		host.procedures.submit_urgent(host, auto_cast run, data, auto_cast discard, urgency)
	}
}

notify :: proc(host: ^Host, method: string, params: any) {
	host.procedures.notify(host, method, params)
}

request :: proc(host: ^Host, id, method: string) {
	host.procedures.request(host, id, method)
}

post_to_owner :: proc(host: ^Host, run: proc(data: ^$T, owner: ^Owner), data: ^T, discard: proc(data: ^T)) {
	assert(discard != nil, "a posted call needs a discard procedure")
	host.procedures.post_to_owner(host, auto_cast run, data, auto_cast discard)
}

current_view :: proc(owner: ^Owner) -> ^snapshot.View {
	return owner.procedures.current_view(owner)
}

publish_index :: proc(owner: ^Owner, new_index: ^index.Snapshot) {
	owner.procedures.publish_index(owner, new_index)
}

publish_platforms :: proc(owner: ^Owner, platforms: []snapshot.Platform, pending: int) {
	if owner.procedures.publish_platforms == nil {
		return
	}
	owner.procedures.publish_platforms(owner, platforms, pending)
}
