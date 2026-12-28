package usages

import "../index"
import "../request"
import "../snapshot"
import "../syntax"
import "../workspace"
import "core:os"
import "core:strings"

@(private = "file")
Outside_Search :: struct {
	using search: ^Search,
	subject:      ^Subject,
	packages:     map[string]workspace.Surveyed_Package,
	importers:    index.Importers,
	imports:      map[string][]string,
}

visit_excluded :: proc(search: ^Search, subject: ^Subject, data: ^$T, each: proc(usage: ^Usage, data: ^T)) {
	if len(search.view.settings.excluded) > 0 {
		visit_packages_outside(search, subject, {data, (proc(usage: ^Usage, data: rawptr))(rawptr(each))}, .Excluded)
	}
}

visit_collections_outside :: proc(search: ^Search, subject: ^Subject, data: ^$T, each: proc(usage: ^Usage, data: ^T)) {
	visit_packages_outside(search, subject, {data, (proc(usage: ^Usage, data: rawptr))(rawptr(each))}, .Collections)
}

code_outside :: proc(search: ^Search, kind: Outside_Code) -> []workspace.Surveyed_Package {
	if known, is_known := search.surveys[kind].?; is_known {
		return known
	}
	surveyed: []workspace.Surveyed_Package
	switch kind {
	case .Excluded:
		surveyed = workspace.survey_excluded_packages(search.view.settings, &search.ctx.cancellation, context.allocator)
	case .Collections:
		surveyed = workspace.survey_collections_outside(search.view.settings, &search.ctx.cancellation, context.allocator)
	}
	search.surveys[kind] = surveyed
	return surveyed
}

@(private)
visit_packages_outside :: proc(search: ^Search, subject: ^Subject, visitor: Visitor, kind: Outside_Code) {
	if subject.reach == .File || !subject.is_in_workspace || search.view.index == nil {
		return
	}
	surveyed := code_outside(search, kind)
	if len(surveyed) == 0 {
		return
	}
	outside := Outside_Search {
		search    = search,
		subject   = subject,
		packages  = make(map[string]workspace.Surveyed_Package),
		importers = index.importers_of(search.view.index, subject.directory),
		imports   = make(map[string][]string),
	}
	for found in surveyed {
		outside.packages[found.directory] = found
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
			if snapshot.find_open_file(search.view, file.path) == nil && mentions(search, file.path, word) && reaches_subject(&outside, found.directory) {
				visit_outside_file(&outside, file.path, word, visitor)
				trim(search, file_at(search, file.path))
			}
		}
	}
}

@(private = "file")
mentions :: proc(search: ^Search, path, word: string) -> bool {
	Mention :: struct {
		word:     string,
		is_found: bool,
	}
	mention := Mention{word, false}
	snapshot.visit_file(search.files, path, &mention, proc(file: ^syntax.File, mention: ^Mention) {
		mention.is_found = index.has_word(file.text, mention.word)
	})
	return mention.is_found
}

@(private = "file")
visit_outside_file :: proc(outside: ^Outside_Search, path, word: string, visitor: Visitor) {
	if outside.subject.is_package {
		visit_importing_file(outside.search, outside.subject, path, visitor)
		return
	}
	words := make([dynamic]Word)
	append(&words, Word{word, outside.subject.directory})
	visit_file(outside.search, outside.subject, word, path, &words, visitor)
}

@(private = "file")
reaches_subject :: proc(outside: ^Outside_Search, start: string) -> bool {
	seen := make(map[string]bool, context.temp_allocator)
	waiting := make([dynamic]string, context.temp_allocator)
	append(&waiting, start)
	for len(waiting) > 0 {
		directory := pop(&waiting)
		if directory == outside.subject.directory || index.is_importer(outside.importers, directory) {
			return true
		}
		if directory not_in seen && directory in outside.packages {
			seen[directory] = true
			append(&waiting, ..directories_imported_by(outside, directory))
		}
	}
	return false
}

@(private = "file")
directories_imported_by :: proc(outside: ^Outside_Search, directory: string) -> []string {
	if known, is_known := outside.imports[directory]; is_known {
		return known
	}
	directories := make([dynamic]string)
	Imported :: struct {
		search:      ^Search,
		directories: ^[dynamic]string,
	}
	imported := Imported{outside.search, &directories}
	for listed in outside.packages[directory].files {
		snapshot.visit_file(outside.search.files, listed.path, &imported, proc(file: ^syntax.File, imported: ^Imported) {
			for found in imports_of(imported.search, file) {
				append(imported.directories, strings.clone(found.directory))
			}
		})
	}
	outside.imports[directory] = directories[:]
	return directories[:]
}
