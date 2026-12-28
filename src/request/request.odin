package request

import "../cancellation"
import "../index"
import "../lsp"
import "../sema"
import "../snapshot"
import "../syntax"
import "../text"
import "../trace"
import "core:strings"

Failure :: struct {
	code:    lsp.Error_Code,
	message: string,
}

Output :: struct {
	data:    rawptr,
	send:    proc(data: rawptr, body: string),
	changed: proc(data: rawptr, path: string),
}

Shared :: struct {
	client:       ^lsp.Client,
	providers:    ^Providers,
	cancellation: cancellation.Token,
	output:       Output,
	turns:        Turns,
	turn:         Turn,
	results:      ^Token_Results,
	has_turn:     bool,
	needs_turn:    bool,
	waits:         Wait,
	index_resumes: int,
	is_verified:   bool,
	is_listing:    bool,
	holds:        syntax.Holds,
	readers:      [dynamic]^Context,
}

Context :: struct {
	using shared: ^Shared,
	view:         ^snapshot.View,
	files:        snapshot.Request_Files,
	file:         ^syntax.File,
	resolver:     sema.Session,
	failure:      Failure,
	follows:      Follows,
	branch:       Maybe(int),
}

Turn :: enum {
	Large_Search,
	Decoration,
}

Wait :: enum {
	Turn,
	Index,
	Verified,
}

MAX_INDEX_RESUMES :: 3

Turns :: struct {
	data: rawptr,
	take: proc(data: rawptr, turn: Turn) -> bool,
}

begin :: proc(ctx: ^Context, shared: ^Shared, client: ^lsp.Client, view: ^snapshot.View, cache: ^sema.Cache, providers: ^Providers) {
	shared.client = client
	shared.providers = providers
	ctx.shared = shared
	open_reading(ctx, view, cache)
}

@(private)
open_reading :: proc(ctx: ^Context, view: ^snapshot.View, cache: ^sema.Cache) {
	ctx.view = view
	ctx.files = snapshot.begin_files(view)
	ctx.resolver = sema.begin(&ctx.files, cache, &ctx.cancellation)
}

@(private)
close_reading :: proc(ctx: ^Context) {
	trace.zone("request: close reading")
	sema.end(&ctx.resolver)
	snapshot.end_files(&ctx.files)
	snapshot.release(ctx.view)
}

replace_view :: proc(ctx: ^Context, view: ^snapshot.View) {
	cache := ctx.resolver.cache
	close_reading(ctx)
	open_reading(ctx, view, cache)
}

end :: proc(ctx: ^Context) {
	end_readers(ctx)
	close_reading(ctx)
	syntax.drop_holds(&ctx.holds)
}

keep :: proc(ctx: ^Context, file: ^syntax.File) -> ^syntax.File {
	return syntax.keep(&ctx.holds, file)
}

adopt :: proc(ctx: ^Context, file: ^syntax.File) -> ^syntax.File {
	return syntax.adopt(&ctx.holds, file)
}

take_turn :: proc(ctx: ^Context, turn := Turn.Large_Search) -> bool {
	if ctx.turns.take == nil || ctx.has_turn {
		return true
	}
	if ctx.needs_turn {
		return false
	}
	ctx.turn = turn
	ctx.has_turn = ctx.turns.take(ctx.turns.data, turn)
	ctx.needs_turn = !ctx.has_turn
	ctx.waits = .Turn
	return ctx.has_turn
}

need_verified :: proc(ctx: ^Context) -> bool {
	if ctx.needs_turn {
		return false
	}
	if ctx.turns.take == nil || ctx.is_listing || ctx.is_verified {
		return true
	}
	ctx.needs_turn = true
	ctx.waits = .Verified
	return false
}

need_index :: proc(ctx: ^Context) -> bool {
	if ctx.needs_turn {
		return false
	}
	if ctx.turns.take == nil || ctx.is_listing || index.covers(ctx.view.index, ctx.view.root) {
		return true
	}
	switch {
	case ctx.view.index == nil:
		fail(ctx, .Request_Failed, "the workspace is still being indexed. Try again in a moment")
	case ctx.index_resumes >= MAX_INDEX_RESUMES:
		fail(ctx, .Request_Failed, "files keep changing on disk")
	case:
		ctx.needs_turn = true
		ctx.waits = .Index
	}
	return false
}

pause :: proc(ctx: ^Context) {
	end_readers(ctx)
	ctx.readers = nil
	sema.end(&ctx.resolver)
	ctx.file = nil
	syntax.drop_holds(&ctx.holds)
	snapshot.drop_files(&ctx.files)
	ctx.needs_turn = false
}

is_cancelled :: proc(ctx: ^Context) -> bool {
	return cancellation.is_cancelled(&ctx.cancellation)
}

fail :: proc(ctx: ^Context, code: lsp.Error_Code, message: string) {
	ctx.failure = {code, message}
}

notify :: proc(ctx: ^Context, method: string, params: any) {
	if ctx.output.send != nil && !is_cancelled(ctx) {
		ctx.output.send(ctx.output.data, lsp.encode_notification(method, params))
	}
}

report_change :: proc(ctx: ^Context, path: string) {
	if ctx.output.changed != nil {
		ctx.output.changed(ctx.output.data, path)
	}
}

file_at :: proc(ctx: ^Context, path: string) -> ^syntax.File {
	return snapshot.hold_file(&ctx.files, path)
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
		snapshot.visit_file(&ctx.files, path, &each, proc(file: ^syntax.File, each: ^Visit) {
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
	trace.zone("request: run", method.name)
	if method.needs_document && !is_cancelled(ctx) {
		if path == "" {
			fail(ctx, .Invalid_Params, "the parameters name no document")
		} else if file := file_at(ctx, path); file == nil {
			fail(ctx, .Invalid_Params, "the document is neither open nor readable")
		} else {
			ctx.file = keep(ctx, file)
			ctx.follows = method.follows
			if method.follows == .File || method.follows == .Cursor {
				follow_file(ctx)
			}
		}
	}
	if !is_cancelled(ctx) && ctx.failure.code == .None {
		response = method.run(ctx, id, params)
	}
	if was_changed(ctx) {
		return lsp.encode_error(id, .Content_Modified, "a file changed on disk while the request was running")
	}
	switch cancellation.reason_of(&ctx.cancellation) {
	case .Cancelled:
		return lsp.encode_error(id, .Request_Cancelled, "the request was cancelled")
	case .Content_Modified:
		return lsp.encode_error(id, .Content_Modified, "a document changed while the request was running")
	case .None:
	}
	if ctx.failure.code != .None {
		return lsp.encode_error(id, ctx.failure.code, ctx.failure.message)
	}
	return response
}
