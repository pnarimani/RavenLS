package imports

import "../../lsp"
import "../../request"
import "../../syntax"
import "core:slice"
import "core:strings"

@(private)
organize :: proc(ctx: ^request.Context, imported: []syntax.Import) -> []lsp.Text_Edit {
	edits := make([dynamic]lsp.Text_Edit)
	kept := make([dynamic]syntax.Import, 0, len(imported))
	for first := 0; first < len(imported); {
		last := first
		is_movable := imported[first].is_movable
		for last + 1 < len(imported) && imported[last + 1].run == imported[first].run {
			last += 1
			is_movable &&= imported[last].is_movable
		}
		run := slice.clone(imported[first:last + 1], context.temp_allocator)
		first = last + 1
		end := run[len(run) - 1].end
		if !is_movable || has_errors_before(ctx.file, end) {
			append(&kept, ..run)
			continue
		}
		has_heading := run[0].has_heading
		if has_heading {
			run[0].start = run[0].end_of_comment
		}
		first_kept := len(kept)
		for candidate in run {
			if !is_duplicate(ctx, kept[:], candidate) {
				append(&kept, candidate)
			}
		}
		slice.stable_sort_by(kept[first_kept:], comes_before)
		written := write_run(ctx, kept[first_kept:], !has_heading)
		start := run[0].start
		if written == "" {
			append(&edits, ..request.remove_imports(ctx, ctx.file, imported, run))
		} else if written != ctx.file.text[start:end] {
			append(&edits, lsp.Text_Edit{request.range_of(ctx, ctx.file, start, end), written})
		}
	}
	return edits[:]
}

@(private)
comes_before :: proc(a, b: syntax.Import) -> bool {
	if a.path != b.path {
		return request.is_import_before(a.path, b.path)
	}
	return request.import_name_of(a) < request.import_name_of(b)
}

@(private)
is_duplicate :: proc(ctx: ^request.Context, kept: []syntax.Import, candidate: syntax.Import) -> bool {
	written := ctx.file.text[candidate.start:candidate.end]
	if len(candidate.declaration.attributes) > 0 || strings.contains(written, "//") || strings.contains(written, "/*") {
		return false
	}
	for other in kept {
		if other.path == candidate.path && request.import_name_of(other) == request.import_name_of(candidate) {
			return true
		}
	}
	return false
}

@(private)
write_run :: proc(ctx: ^request.Context, run: []syntax.Import, has_groups: bool) -> string {
	newline := syntax.newline_of(ctx.file)
	written := strings.builder_make()
	for item, i in run {
		if i > 0 {
			strings.write_string(&written, newline)
			if has_groups && request.group_of_import(item.path) != request.group_of_import(run[i - 1].path) {
				strings.write_string(&written, newline)
			}
		}
		strings.write_string(&written, ctx.file.text[item.start:item.end])
	}
	return strings.to_string(written)
}
