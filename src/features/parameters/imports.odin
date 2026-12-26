package parameters

import "../../refactor"
import "../../request"
import "../../syntax"
import "../../text"
import "../../usages"
import "core:slice"
import "core:strings"

@(private)
drop_unused_imports :: proc(r: ^Refactoring) {
	refactor.sort(&r.plan)
	paths := make([dynamic]string)
	for edits in r.files {
		append(&paths, edits.path)
	}
	for path in paths {
		if r.reason != "" || request.is_cancelled(r.search.ctx) {
			return
		}
		file := usages.file_at(r.search, path)
		if file == nil {
			continue
		}
		imported := syntax.list_imports(file)
		touched := named_near_edits(&r.plan, file, imported)
		if len(touched) == 0 {
			continue
		}
		before := request.unused_imports(file.text, file.path, touched)
		changed := refactor.new_text_of(&r.plan, file)
		after := request.unused_imports(changed, file.path, touched)
		unwanted := make([dynamic]syntax.Import)
		for found in after {
			if !slice.contains(names_of(before), request.import_name_of(found)) {
				append(&unwanted, found)
			}
		}
		if len(unwanted) == 0 {
			continue
		}
		for edit in request.remove_imports(r.search.ctx, file, imported, unwanted[:]) {
			start := text.offset_at(file.text, file.lines, edit.range.start, r.search.ctx.client.encoding)
			end := text.offset_at(file.text, file.lines, edit.range.end, r.search.ctx.client.encoding)
			refactor.replace(&r.plan, file, start, end, edit.new_text)
		}
	}
}

@(private = "file")
named_near_edits :: proc(plan: ^refactor.Plan, file: ^syntax.File, imported: []syntax.Import) -> []syntax.Import {
	named := make([dynamic]syntax.Import)
	edits := plan.by_path[file.path]
	if edits == nil {
		return nil
	}
	next: for candidate in imported {
		name := request.import_name_of(candidate)
		for edit in edits.edits {
			first := max(text.line_at(file.lines, edit.start) - 1, 0)
			last := min(text.line_at(file.lines, edit.end) + 1, len(file.lines) - 1)
			from, _ := text.line_span(file.text, file.lines, first)
			_, to := text.line_span(file.text, file.lines, last)
			if strings.contains(file.text[from:to], name) {
				append(&named, candidate)
				continue next
			}
		}
	}
	return named[:]
}

@(private = "file")
names_of :: proc(imported: []syntax.Import) -> []string {
	names := make([]string, len(imported))
	for found, i in imported {
		names[i] = request.import_name_of(found)
	}
	return names
}
