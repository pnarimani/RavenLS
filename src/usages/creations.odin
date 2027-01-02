package usages

import "../index"
import "../request"
import "../sema"
import "../snapshot"
import "../syntax"
import "../workspace"
import "base:runtime"
import "core:os"
import "core:slice"
import "core:strings"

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
	words := words_naming(search, subject)
	for path in files_creating(search, subject) {
		if request.is_cancelled(search.ctx) {
			return
		}
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		candidate := Candidate{words = words}
		snapshot.visit_file(search.files, path, &candidate, find_places)
		if len(candidate.places) == 0 {
			continue
		}
		file := file_at(search, path)
		if file == nil {
			continue
		}
		session := session_for(search, file)
		listed := make([dynamic]int, context.temp_allocator)
		for creation in sema.creations_in(session, file, candidate.places, context.temp_allocator) {
			if is_subject(session, creation.type, subject) {
				append(&listed, creation.start)
				each(file, creation.start, creation.end, data)
			}
		}
		if other := session_of_declaration(search, subject); other != search.resolver && other != session {
			for creation in sema.creations_in(other, file, candidate.places, context.temp_allocator) {
				if is_subject(other, creation.type, subject) && !slice.contains(listed[:], creation.start) {
					each(file, creation.start, creation.end, data)
				}
			}
		}
		trim(search, file)
	}
}

@(private = "file")
session_of_declaration :: proc(search: ^Search, subject: ^Subject) -> ^sema.Session {
	file := file_at(search, subject.path)
	return session_for(search, file) if file != nil else search.resolver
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

@(private = "file")
Candidate :: struct {
	words:  []string,
	places: []int,
}

@(private = "file")
find_places :: proc(file: ^syntax.File, candidate: ^Candidate) {
	places := make([dynamic]int, context.temp_allocator)
	for word in candidate.words {
		append(&places, ..sema.places_of(file, word))
	}
	for at := 0; at < len(file.text); at += 1 {
		next := strings.index_byte(file.text[at:], '{')
		if next < 0 {
			break
		}
		at += next
		if may_be_implied(file.text, at) {
			append(&places, at)
		}
	}
	slice.sort(places[:])
	candidate.places = places[:]
}

@(private = "file")
may_be_implied :: proc(text: string, brace: int) -> bool {
	before := strings.trim_right_space(text[:brace])
	if before == "" {
		return false
	}
	switch before[len(before) - 1] {
	case '(', ',', '=', '{', '[', ':', '?', '+', '-', '*', '/', '|', '&', '!', '<', '>', '%', '~', '^':
		return true
	}
	line := before[strings.last_index_byte(before, '\n') + 1:]
	switch word := word_ending(before); word {
	case "return", "or_else", "in", "not_in", "case":
		return true
	case "else":
		return !strings.has_suffix(strings.trim_right_space(before[:len(before) - len(word)]), "}")
	}
	return strings.contains(line, "//") || before[len(before) - 1] == ')' && strings.contains(line, "cast(")
}

@(private = "file")
word_ending :: proc(text: string) -> string {
	start := len(text)
	for start > 0 && index.is_word_byte(text[start - 1]) {
		start -= 1
	}
	return text[start:]
}

@(private = "file")
words_naming :: proc(search: ^Search, subject: ^Subject) -> []string {
	Aliases :: struct {
		word:  string,
		words: ^[dynamic]string,
	}
	words := make([dynamic]string)
	append(&words, subject.name)
	for i := 0; i < len(words); i += 1 {
		aliases := Aliases{words[i], &words}
		for path in files_aliasing(search, subject, words[i]) {
			if request.is_cancelled(search.ctx) {
				return words[:]
			}
			snapshot.visit_file(search.files, path, &aliases, proc(file: ^syntax.File, aliases: ^Aliases) {
				for place in sema.places_of(file, aliases.word) {
					alias := alias_declared_at(file.text, place, place + len(aliases.word))
					if alias != "" && !slice.contains(aliases.words[:], alias) {
						append(aliases.words, strings.clone(alias))
					}
				}
			})
		}
	}
	return words[:]
}

@(private = "file")
files_aliasing :: proc(search: ^Search, subject: ^Subject, word: string) -> []string {
	paths := make([dynamic]string, context.temp_allocator)
	if is_local(subject) {
		append(&paths, subject.path)
		return paths[:]
	}
	found, _ := snapshot.files_mentioning(search.view, word, context.temp_allocator)
	for candidate in found {
		append(&paths, candidate.path)
	}
	if workspace.is_library(search.view.settings, subject.directory) {
		append(&paths, ..index.files_of_packages(search.view.index, nil, false, subject.directory, context.temp_allocator))
	}
	return paths[:]
}

@(private = "file")
alias_declared_at :: proc(text: string, start, end: int) -> string {
	if strings.has_prefix(strings.trim_left_space(text[end:]), "{") {
		return ""
	}
	before := text[:start]
	if strings.has_suffix(before, ".") {
		before = before[:len(before) - 1]
		before = before[:len(before) - len(word_ending(before))]
	}
	before = strings.trim_right_space(strings.trim_right(strings.trim_right_space(before), "("))
	if !strings.has_suffix(before, "::") {
		return ""
	}
	return word_ending(strings.trim_right_space(before[:len(before) - 2]))
}
