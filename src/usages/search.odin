package usages

import "../index"
import "../request"
import "../sema"
import "../snapshot"
import "../syntax"
import "base:runtime"
import "core:os"

Search :: struct {
	ctx:         ^request.Context,
	is_complete: bool,
}

Usage :: struct {
	using occurrence: sema.Occurrence,
	file:             ^syntax.File,
	session:          ^sema.Session,
}

begin :: proc(search: ^Search, ctx: ^request.Context) {
	search^ = {ctx = ctx, is_complete = true}
}

end :: proc(search: ^Search) {
}

visit :: proc(search: ^Search, subject: ^Subject, data: ^$T, each: proc(usage: ^Usage, data: ^T)) -> (completed: bool) {
	return visit_usages(search, subject, data, auto_cast each)
}

session_for :: proc(search: ^Search, file: ^syntax.File) -> ^sema.Session {
	return &search.ctx.resolver
}

@(private)
Visitor :: proc(usage: ^Usage, data: rawptr)

@(private = "file")
visit_usages :: proc(search: ^Search, subject: ^Subject, data: rawptr, each: Visitor) -> (completed: bool) {
	for path in candidates(search, subject, subject.name) {
		if request.is_cancelled(search.ctx) {
			return false
		}
		visit_file(search, subject, subject.name, path, data, each)
		sema.trim(&search.ctx.resolver)
	}
	return !request.is_cancelled(search.ctx)
}

@(private = "file")
visit_file :: proc(search: ^Search, subject: ^Subject, word, path: string, data: rawptr, each: Visitor) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	file := request.file_at(search.ctx, path)
	if file == nil {
		return
	}
	session := session_for(search, file)
	for occurrence in sema.occurrences_of(session, file, word, context.temp_allocator) {
		if is_subject(session, occurrence.symbol, subject) || is_subject(session, occurrence.written, subject) {
			usage := Usage{occurrence, file, session}
			each(&usage, data)
		}
	}
}

@(private = "file")
candidates :: proc(search: ^Search, subject: ^Subject, word: string) -> []string {
	paths := make([dynamic]string)
	if subject.reach == .File {
		append(&paths, subject.path)
		return paths[:]
	}
	found, is_complete := snapshot.files_mentioning(search.ctx.view, word, context.temp_allocator)
	search.is_complete &&= is_complete
	append_matching(&paths, found, subject, search.ctx.file.path, true)
	append_matching(&paths, found, subject, search.ctx.file.path, false)
	return paths[:]
}

@(private = "file")
append_matching :: proc(paths: ^[dynamic]string, found: []index.Indexed_File, subject: ^Subject, first: string, is_near: bool) {
	for file in found {
		is_in_package := os.dir(file.path) == subject.directory
		if subject.reach == .Package && !is_in_package {
			continue
		}
		if is_near == (is_in_package || file.path == first) {
			append(paths, file.path)
		}
	}
}
