package request

import "../index"
import "../syntax"
import "../workspace"

Importers :: struct {
	files: map[string][dynamic]string,
}

find_likely_importers :: proc(ctx: ^Context, directory: string) -> (importers: Importers) {
	importers.files = make(map[string][dynamic]string, context.temp_allocator)
	if ctx.view.index == nil {
		return
	}
	for file in index.files_mentioning(ctx.view.index, last_word(directory), context.temp_allocator) {
		importer := workspace.directory_of(file.path)
		if importer not_in importers.files {
			importers.files[importer] = make([dynamic]string, context.temp_allocator)
		}
		append(&importers.files[importer], file.path)
	}
	return
}

imports_package :: proc(ctx: ^Context, importers: ^Importers, importer, wanted: string) -> bool {
	Search :: struct {
		importer, wanted: string,
		is_found:         bool,
	}
	search := Search{importer, wanted, false}
	for path in importers.files[importer] {
		visit_files(ctx, {path}, &search, proc(ctx: ^Context, file: ^syntax.File, search: ^Search) {
			for imported in syntax.list_imports(file, context.temp_allocator) {
				directory := workspace.resolve_path(ctx.view.settings, search.importer, imported.path, context.temp_allocator) or_continue
				search.is_found ||= directory == search.wanted
			}
		})
		if search.is_found {
			return true
		}
	}
	return false
}

@(private = "file")
last_word :: proc(directory: string) -> string {
	end := len(directory)
	for end > 0 && !index.is_word_byte(directory[end - 1]) {
		end -= 1
	}
	start := end
	for start > 0 && index.is_word_byte(directory[start - 1]) {
		start -= 1
	}
	return directory[start:end]
}
