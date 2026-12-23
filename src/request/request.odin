package request

import "../lsp"
import "../syntax"
import "../text"
import "../workspace"
import "core:sync"

Client :: struct {
	encoding:     text.Encoding,
	capabilities: lsp.Client_Capabilities,
}

Cancellation :: enum {
	None,
	Cancelled,
	Content_Modified,
}

Failure :: struct {
	code:    lsp.Error_Code,
	message: string,
}

Context :: struct {
	client:       ^Client,
	view:         ^workspace.View,
	file:         ^syntax.File,
	cancellation: Cancellation,
	failure:      Failure,
	held_files:   [dynamic]^syntax.File,
}

Stale_Policy :: enum {
	Cancel,
	Answer,
}

Method :: struct {
	name:  string,
	stale: Stale_Policy,
	run:   proc(ctx: ^Context, id: lsp.Request_Id, params: string) -> (response: string),
}

Feature :: struct {
	methods:   []Method,
	advertise: proc(capabilities: ^lsp.Server_Capabilities, client: ^Client),
}

method :: proc "contextless" (name: string, $handle: proc(ctx: ^Context, params: $P) -> $R, stale := Stale_Policy.Cancel) -> Method {
	run :: proc(ctx: ^Context, id: lsp.Request_Id, raw_params: string) -> (response: string) {
		params: P
		if !lsp.decode(raw_params, &params) {
			fail(ctx, .Invalid_Params, "the parameters do not fit this method")
			return ""
		}
		result := handle(ctx, params)
		if is_cancelled(ctx) || ctx.failure.code != .None {
			return ""
		}
		return lsp.encode_result(id, result)
	}
	return {name, stale, run}
}

is_cancelled :: proc(ctx: ^Context) -> bool {
	return sync.atomic_load_explicit(&ctx.cancellation, .Relaxed) != .None
}

cancel :: proc(ctx: ^Context, reason: Cancellation) {
	sync.atomic_store(&ctx.cancellation, reason)
}

fail :: proc(ctx: ^Context, code: lsp.Error_Code, message: string) {
	ctx.failure = {code, message}
}

file_at :: proc(ctx: ^Context, path: string) -> ^syntax.File {
	if file := workspace.find_open_file(ctx.view, path); file != nil {
		return file
	}
	for file in ctx.held_files {
		if file.path == path {
			return file
		}
	}
	file := workspace.load_source(ctx.view.sources, path)
	if file != nil {
		append(&ctx.held_files, file)
	}
	return file
}

offset_at :: proc(ctx: ^Context, position: lsp.Position) -> int {
	return text.offset_at(ctx.file.text, ctx.file.lines, position, ctx.client.encoding)
}

range_of :: proc(ctx: ^Context, file: ^syntax.File, start, end: int) -> lsp.Range {
	return text.range_at(file.text, file.lines, start, end, ctx.client.encoding)
}

location_of :: proc(ctx: ^Context, file: ^syntax.File, start, end: int) -> lsp.Location {
	return {file.uri, range_of(ctx, file, start, end)}
}

run :: proc(ctx: ^Context, method: Method, id: lsp.Request_Id, params, path: string) -> (response: string) {
	if path != "" && !is_cancelled(ctx) {
		ctx.file = file_at(ctx, path)
		if ctx.file == nil {
			fail(ctx, .Invalid_Params, "the document is neither open nor readable")
		}
	}
	if !is_cancelled(ctx) && ctx.failure.code == .None {
		response = method.run(ctx, id, params)
	}
	switch sync.atomic_load(&ctx.cancellation) {
	case .Cancelled:
		return lsp.encode_error(id, .Request_Cancelled, "the request was cancelled")
	case .Content_Modified:
		return lsp.encode_error(id, .Content_Modified, "the document changed while the request was running")
	case .None:
	}
	if ctx.failure.code != .None {
		return lsp.encode_error(id, ctx.failure.code, ctx.failure.message)
	}
	return response
}

release :: proc(ctx: ^Context) {
	for file in ctx.held_files {
		syntax.release(file)
	}
	workspace.release_view(ctx.view)
}
