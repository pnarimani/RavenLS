package request

import "../cancellation"
import "../lsp"
import "../sema"
import "../snapshot"
import "../syntax"
import "../text"
import "core:strings"

Failure :: struct {
	code:    lsp.Error_Code,
	message: string,
}

Context :: struct {
	client:       ^lsp.Client,
	view:         ^snapshot.View,
	file:         ^syntax.File,
	resolver:     sema.Session,
	cancellation: cancellation.Token,
	failure:      Failure,
	held_files:   [dynamic]^syntax.File,
	providers:    ^Providers,
}

begin :: proc(ctx: ^Context, client: ^lsp.Client, view: ^snapshot.View, cache: ^sema.Cache, providers: ^Providers) {
	ctx.client = client
	ctx.view = view
	ctx.providers = providers
	ctx.held_files = make([dynamic]^syntax.File)
	ctx.resolver = sema.begin(view, cache, &ctx.cancellation)
}

end :: proc(ctx: ^Context) {
	sema.end(&ctx.resolver)
	for file in ctx.held_files {
		snapshot.return_file(ctx.view, file)
	}
	snapshot.release(ctx.view)
}

is_cancelled :: proc(ctx: ^Context) -> bool {
	return cancellation.is_cancelled(&ctx.cancellation)
}

fail :: proc(ctx: ^Context, code: lsp.Error_Code, message: string) {
	ctx.failure = {code, message}
}

file_at :: proc(ctx: ^Context, path: string) -> ^syntax.File {
	if file := snapshot.find_open_file(ctx.view, path); file != nil {
		return file
	}
	for file in ctx.held_files {
		if file.path == path {
			return file
		}
	}
	file := snapshot.take_file(ctx.view, path)
	if file != nil {
		append(&ctx.held_files, file)
	}
	return file
}

visit_files :: proc(ctx: ^Context, paths: []string, data: ^$T, visit: proc(ctx: ^Context, file: ^syntax.File, data: ^T)) -> (completed: bool) {
	Visit :: struct {
		ctx:   ^Context,
		data:  ^T,
		visit: proc(ctx: ^Context, file: ^syntax.File, data: ^T),
	}
	each := Visit{ctx, data, visit}
	for path in paths {
		if is_cancelled(ctx) {
			return false
		}
		snapshot.visit_file(ctx.view, path, &each, proc(file: ^syntax.File, each: ^Visit) {
			each.visit(each.ctx, file, each.data)
		})
	}
	return !is_cancelled(ctx)
}

package_files :: proc(ctx: ^Context, directory: string) -> []string {
	return snapshot.package_files(ctx.view, directory)
}

offset_at :: proc(ctx: ^Context, position: lsp.Position) -> int {
	return text.offset_at(ctx.file.text, ctx.file.lines, position, ctx.client.encoding)
}

range_of :: proc(ctx: ^Context, file: ^syntax.File, start, end: int) -> lsp.Range {
	return text.range_at(file.text, file.lines, start, end, ctx.client.encoding)
}

location_of :: proc(ctx: ^Context, file: ^syntax.File, start, end: int) -> lsp.Location {
	return {strings.clone(file.uri), range_of(ctx, file, start, end)}
}

run :: proc(ctx: ^Context, method: Method, id: lsp.Request_Id, params, path: string) -> (response: string) {
	if method.needs_document && !is_cancelled(ctx) {
		if path == "" {
			fail(ctx, .Invalid_Params, "the parameters name no document")
		} else if ctx.file = file_at(ctx, path); ctx.file == nil {
			fail(ctx, .Invalid_Params, "the document is neither open nor readable")
		}
	}
	if !is_cancelled(ctx) && ctx.failure.code == .None {
		response = method.run(ctx, id, params)
	}
	switch cancellation.reason_of(&ctx.cancellation) {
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
