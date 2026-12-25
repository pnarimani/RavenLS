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
	if configuration := configuration_of_file(ctx); configuration != ctx.view.settings.configuration_index {
		reconfigure(ctx, configuration)
	}
}

@(private)
configuration_of_file :: proc(ctx: ^Context) -> int {
	settings := ctx.view.settings
	if ctx.file == nil {
		return settings.configuration_index
	}
	name := os.base(ctx.file.path)
	tags := syntax.tree(ctx.file).tags[:]
	if !workspace.belongs_to_target(name, tags, settings.target) {
		if configuration, is_found := workspace.configuration_for(settings, name, tags); is_found {
			return configuration
		}
	}
	return settings.configuration_index
}

@(private)
follow_cursor :: proc(ctx: ^Context, position: lsp.Position) {
	if ctx.follows != .Cursor && ctx.follows != .Branch || ctx.file == nil || !strings.contains(ctx.file.text, "when") {
		return
	}
	if !workspace.belongs_to_target(os.base(ctx.file.path), syntax.tree(ctx.file).tags[:], ctx.view.settings.target) {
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
		ctx.branch = offset
	}
}

@(private)
configuration_taking :: proc(ctx: ^Context, path: []^ast.Node, offset: int) -> (configuration: int, ok: bool) {
	for _, i in ctx.view.settings.configurations {
		if is_cancelled(ctx) {
			return
		}
		if i == ctx.view.settings.configuration_index {
			continue
		}
		truth := may_take(ctx, i, path)
		is_listed := i >= ctx.view.settings.project_count && !slice.contains(workspace.USUAL_TARGETS, ctx.view.settings.configurations[i].target.name)
		if truth != .False && !(truth == .Unknown && is_listed) && takes(ctx, i, offset) {
			return i, true
		}
	}
	return
}

@(private)
also_taking :: proc(ctx: ^Context) -> []^Context {
	offset, is_in_branch := ctx.branch.?
	if !is_in_branch {
		return nil
	}
	path := syntax.path_at(ctx.file, offset, context.temp_allocator)
	settings := ctx.view.settings
	others := make([dynamic]^Context)
	for candidate, i in settings.configurations {
		is_listed := i >= settings.project_count && !slice.contains(workspace.USUAL_TARGETS, candidate.target.name)
		if !is_cancelled(ctx) && i != settings.configuration_index && !is_listed && may_take(ctx, i, path) != .False && takes(ctx, i, offset) {
			append(&others, reader_for(ctx, i))
		}
	}
	return others[:]
}

@(private = "file")
may_take :: proc(ctx: ^Context, configuration: int, path: []^ast.Node) -> index.Truth {
	settings := workspace.settings_of_configuration(ctx.view.settings, configuration)
	if !workspace.belongs_to_target(os.base(ctx.file.path), syntax.tree(ctx.file).tags[:], settings.target) {
		return .False
	}
	truth, _ := index.truth_along(ctx.file, path, settings)
	return truth
}

@(private = "file")
takes :: proc(ctx: ^Context, configuration, offset: int) -> bool {
	view := snapshot.reconfigured(ctx.view, configuration)
	defer snapshot.release(view)
	files := snapshot.begin_files(view)
	defer snapshot.end_files(&files)
	session := new(sema.Session, context.temp_allocator)
	session^ = sema.begin(&files, ctx.resolver.cache, &ctx.cancellation)
	defer sema.end(session)
	return sema.is_compiled_at(session, ctx.file, offset)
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
