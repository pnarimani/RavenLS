package request

import "../index"
import "../lsp"
import "../sema"
import "../snapshot"
import "../syntax"
import "../workspace"
import "core:odin/ast"
import "core:os"
import "core:slice"
import "core:strings"

@(private)
follow_file :: proc(ctx: ^Context) {
	name := os.base(ctx.file.path)
	tags := syntax.tree(ctx.file).tags[:]
	if workspace.belongs_to_target(name, tags, ctx.view.settings.target) {
		return
	}
	if configuration, is_found := workspace.configuration_for(ctx.view.settings, name, tags); is_found {
		reconfigure(ctx, configuration)
	}
}

@(private)
follow_cursor :: proc(ctx: ^Context, position: lsp.Position) {
	if ctx.follows != .Cursor || ctx.file == nil || !strings.contains(ctx.file.text, "when") {
		return
	}
	offset := offset_at(ctx, position)
	path := syntax.path_at(ctx.file, offset, context.temp_allocator)
	truth, is_branched := index.truth_along(ctx.file, path, ctx.view.settings)
	if !is_branched || truth == .True || truth == .Unknown && sema.is_compiled_at(&ctx.resolver, ctx.file, offset) {
		return
	}
	if configuration, is_found := configuration_taking(ctx, path, offset); is_found {
		reconfigure(ctx, configuration)
	}
}

@(private = "file")
configuration_taking :: proc(ctx: ^Context, path: []^ast.Node, offset: int) -> (configuration: int, ok: bool) {
	name := os.base(ctx.file.path)
	tags := syntax.tree(ctx.file).tags[:]
	settings := ctx.view.settings
	for candidate, i in settings.configurations {
		if is_cancelled(ctx) {
			return
		}
		if i == settings.configuration_index || !workspace.belongs_to_target(name, tags, candidate.target) {
			continue
		}
		truth, _ := index.truth_along(ctx.file, path, workspace.settings_of_configuration(settings, i))
		if truth == .False || truth == .Unknown && i >= settings.project_count && !slice.contains(workspace.USUAL_TARGETS, candidate.target.name) {
			continue
		}
		if takes(ctx, i, offset) {
			return i, true
		}
	}
	return
}

@(private = "file")
takes :: proc(ctx: ^Context, configuration, offset: int) -> bool {
	view := snapshot.reconfigured(ctx.view, configuration)
	defer snapshot.release(view)
	files := snapshot.begin_files(view)
	defer snapshot.end_files(&files)
	session := sema.begin(&files, ctx.resolver.cache, &ctx.cancellation)
	defer sema.end(&session)
	return sema.is_compiled_at(&session, ctx.file, offset)
}

reconfigure :: proc(ctx: ^Context, configuration: int) {
	view := snapshot.reconfigured(ctx.view, configuration)
	cache := ctx.resolver.cache
	sema.end(&ctx.resolver)
	snapshot.end_files(&ctx.files)
	snapshot.release(ctx.view)
	ctx.view = view
	ctx.files = snapshot.begin_files(view)
	ctx.resolver = sema.begin(&ctx.files, cache, &ctx.cancellation)
}
