package parameters

import "../../refactor"
import "../../request"
import "../../syntax"
import "../../text"
import "../../usages"
import "core:slice"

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
		if len(imported) == 0 {
			continue
		}
		before := request.unused_imports(file.text, file.path, imported)
		changed := refactor.new_text_of(&r.plan, file)
		after := request.unused_imports(changed, file.path, imported)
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
names_of :: proc(imported: []syntax.Import) -> []string {
	names := make([]string, len(imported))
	for found, i in imported {
		names[i] = request.import_name_of(found)
	}
	return names
}
