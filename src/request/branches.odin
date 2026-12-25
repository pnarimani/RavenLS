package request

import "../sema"
import "../snapshot"
import "../syntax"
import "core:strings"

@(private = "file")
DEEPEST_BRANCH :: 8

Branch :: struct {
	start, end: int,
	reader:     ^Context,
}

branches_elsewhere :: proc(ctx: ^Context, start, end: int) -> []Branch {
	if !strings.contains(ctx.file.text, "when") {
		return nil
	}
	branches := make([dynamic]Branch)
	find_branches(ctx, ctx, start, end, 0, &branches)
	return branches[:]
}

@(private = "file")
find_branches :: proc(ctx, outer: ^Context, start, end, depth: int, branches: ^[dynamic]Branch) {
	skipped, _ := sema.inactive_code(&outer.resolver, ctx.file, context.temp_allocator)
	for span in skipped {
		if is_cancelled(ctx) || span.start > end || span.end < start || span.start == 0 && span.end >= len(strings.trim_right(ctx.file.text, "\r\n")) {
			continue
		}
		brace := strings.index_byte(ctx.file.text[span.start:span.end], '{')
		if brace < 0 {
			continue
		}
		offset := span.start + brace + 1
		path := syntax.path_at(ctx.file, offset, context.temp_allocator)
		configuration := configuration_taking(outer, path, offset) or_continue
		reader := reader_for(ctx, configuration)
		append(branches, Branch{span.start, span.end, reader})
		if depth < DEEPEST_BRANCH {
			find_branches(ctx, reader, max(start, span.start + 1), min(end, span.end - 1), depth + 1, branches)
		}
	}
}

@(private)
reader_for :: proc(ctx: ^Context, configuration: int) -> ^Context {
	for reader in ctx.readers {
		if reader.view.settings.configuration_index == configuration {
			return reader
		}
	}
	reader := new(Context)
	reader.client = ctx.client
	reader.providers = ctx.providers
	reader.file = ctx.file
	reader.results = ctx.results
	reader.view = snapshot.reconfigured(ctx.view, configuration)
	reader.files = snapshot.begin_files(reader.view)
	reader.resolver = sema.begin(&reader.files, ctx.resolver.cache, &ctx.cancellation)
	append(&ctx.readers, reader)
	return reader
}

@(private)
end_readers :: proc(ctx: ^Context) {
	for reader in ctx.readers {
		sema.end(&reader.resolver)
		snapshot.end_files(&reader.files)
		snapshot.release(reader.view)
	}
	clear(&ctx.readers)
}
