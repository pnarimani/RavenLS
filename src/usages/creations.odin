package usages

import "../index"
import "../request"
import "../sema"
import "../syntax"
import "../workspace"
import "base:runtime"
import "core:os"
import "core:slice"

struct_at :: proc(search: ^Search, file: ^syntax.File, offset: int) -> (subject: Subject, ok: bool) {
	session := session_for(search, file)
	occurrence := sema.occurrence_at(session, file, offset, context.temp_allocator) or_return
	declared := sema.struct_of(session, occurrence.symbol) or_return
	return subject_of(search, session, declared)
}

is_local :: proc(subject: ^Subject) -> bool {
	return subject.standing.relation == .Local
}

visit_creations :: proc(search: ^Search, subject: ^Subject, data: ^$T, each: proc(file: ^syntax.File, start, end: int, data: ^T)) {
	for path in files_creating(search, subject) {
		if request.is_cancelled(search.ctx) {
			return
		}
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		file := file_at(search, path)
		if file == nil {
			continue
		}
		session := session_for(search, file)
		for creation in sema.creations_in(session, file, context.temp_allocator) {
			if is_subject(session, creation.type, subject) {
				each(file, creation.start, creation.end, data)
			}
		}
		trim(search, file)
	}
}

@(private = "file")
files_creating :: proc(search: ^Search, subject: ^Subject) -> []string {
	paths := make([dynamic]string)
	if is_local(subject) {
		append(&paths, subject.path)
		return paths[:]
	}
	scope := Scope{sight = .Through_Imports, home = subject.directory}
	is_everywhere := is_known_everywhere(search, subject.directory)
	if !is_everywhere {
		reach_through_imports(search, &scope)
	}
	for path in index.files_of_packages(search.view.index, scope.packages, is_everywhere, subject.directory, context.temp_allocator) {
		append(&paths, path)
	}
	for file in search.view.open_files {
		directory := os.dir(file.path)
		is_searched := !workspace.is_library(search.view.settings, directory) && (is_everywhere || index.is_importer(scope.packages, directory))
		if is_searched || directory == subject.directory {
			append(&paths, file.path)
		}
	}
	slice.sort(paths[:])
	return slice.unique(paths[:])
}
