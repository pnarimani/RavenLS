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
	reader.shared = ctx.shared
	reader.file = ctx.file
	open_reading(reader, snapshot.reconfigured(ctx.view, configuration), ctx.resolver.cache)
	append(&ctx.readers, reader)
	return reader
}

@(private)
was_changed :: proc(ctx: ^Context) -> bool {
	if ctx.files.was_changed {
		return true
	}
	for reader in ctx.readers {
		if reader.files.was_changed {
			return true
		}
	}
	return false
}

@(private)
end_readers :: proc(ctx: ^Context) {
	for reader in ctx.readers {
		close_reading(reader)
	}
	clear(&ctx.readers)
}
