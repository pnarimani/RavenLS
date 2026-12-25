package request

import "../sema"
import "../snapshot"
import "../syntax"
import "../workspace"
import "core:os"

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
