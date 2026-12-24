package usages

import "../index"
import "../request"
import "../snapshot"
import "../workspace"
import "core:os"
import "core:strings"

@(private = "file")
Excluded_Search :: struct {
	using search: ^Search,
	subject:      ^Subject,
	packages:     map[string]workspace.Surveyed_Package,
	importers:    index.Importers,
	imports:      map[string][]string,
}

visit_excluded :: proc(search: ^Search, subject: ^Subject, data: ^$T, each: proc(usage: ^Usage, data: ^T)) {
	visit_excluded_files(search, subject, {data, (proc(usage: ^Usage, data: rawptr))(rawptr(each))})
}

@(private = "file")
visit_excluded_files :: proc(search: ^Search, subject: ^Subject, visitor: Visitor) {
	if subject.reach == .File || search.view.index == nil {
		return
	}
	excluded := Excluded_Search {
		search    = search,
		subject   = subject,
		packages  = make(map[string]workspace.Surveyed_Package),
		importers = index.importers_of(search.view.index, subject.directory),
		imports   = make(map[string][]string),
	}
	surveyed := workspace.survey_excluded_packages(search.view.settings, &search.ctx.cancellation)
	for found in surveyed {
		excluded.packages[found.directory] = found
	}
	word := longest_word(os.base(subject.directory)) if subject.is_package else subject.name
	for found in surveyed {
		if subject.reach == .Package && found.directory != subject.directory {
			continue
		}
		for file in found.files {
			if request.is_cancelled(search.ctx) {
				return
			}
			if snapshot.find_open_file(search.view, file.path) == nil && mentions(search, file.path, word) && reaches_subject(&excluded, found.directory) {
				visit_excluded_file(&excluded, file.path, word, visitor)
				trim(search, file_at(search, file.path))
			}
		}
	}
}

@(private = "file")
mentions :: proc(search: ^Search, path, word: string) -> bool {
	file := file_at(search, path)
	return file != nil && index.has_word(file.text, word)
}

@(private = "file")
visit_excluded_file :: proc(excluded: ^Excluded_Search, path, word: string, visitor: Visitor) {
	if excluded.subject.is_package {
		visit_importing_file(excluded.search, excluded.subject, path, visitor)
		return
	}
	words := make([dynamic]string)
	append(&words, word)
	visit_file(excluded.search, excluded.subject, word, path, &words, visitor)
}

@(private = "file")
reaches_subject :: proc(excluded: ^Excluded_Search, start: string) -> bool {
	seen := make(map[string]bool, context.temp_allocator)
	waiting := make([dynamic]string, context.temp_allocator)
	append(&waiting, start)
	for len(waiting) > 0 {
		directory := pop(&waiting)
		if directory == excluded.subject.directory || index.is_importer(excluded.importers, directory) {
			return true
		}
		if directory not_in seen && directory in excluded.packages {
			seen[directory] = true
			append(&waiting, ..directories_imported_by(excluded, directory))
		}
	}
	return false
}

@(private = "file")
directories_imported_by :: proc(excluded: ^Excluded_Search, directory: string) -> []string {
	if known, is_known := excluded.imports[directory]; is_known {
		return known
	}
	directories := make([dynamic]string)
	for listed in excluded.packages[directory].files {
		file := file_at(excluded.search, listed.path)
		if file == nil {
			continue
		}
		for imported in imports_of(excluded.search, file) {
			append(&directories, strings.clone(imported.directory))
		}
	}
	excluded.imports[directory] = directories[:]
	return directories[:]
}
