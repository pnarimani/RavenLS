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

is_named_through_a_type :: proc(subject: ^Subject) -> bool {
	return subject.kind == .Field || .Enum_Value in subject.flags || subject.standing.relation == .Parameter
}

configurations_with_variants :: proc(search: ^Search, subject: ^Subject) -> []int {
	settings := search.view.settings
	chosen := make([dynamic]int)
	for i in 0 ..< settings.project_count {
		if i != settings.configuration_index && !workspace.repeats_a_build(settings, i) {
			append(&chosen, i)
		}
	}
	variants, depends_on_system := files_for_some_targets(search, subject)
	if len(variants) == 0 && !depends_on_system {
		return chosen[:]
	}
	known := make([dynamic]string, context.temp_allocator)
	append(&known, choice_for(variants, settings.target))
	for i in chosen {
		append(&known, choice_for(variants, settings.configurations[i].target))
	}
	for i in settings.project_count ..< len(settings.configurations) {
		target := settings.configurations[i].target
		choice := choice_for(variants, target)
		is_usual := depends_on_system && target.os != settings.target.os && slice.contains(workspace.USUAL_TARGETS, target.name)
		if i != settings.configuration_index && !workspace.repeats_a_build(settings, i) && (is_usual || brings_another_file(choice, known[:])) {
			append(&chosen, i)
			append(&known, choice)
		}
	}
	return chosen[:]
}

@(private = "file")
choice_for :: proc(files: []^syntax.File, target: workspace.Target) -> string {
	choice := make([]byte, len(files), context.temp_allocator)
	for file, i in files {
		choice[i] = '1' if index.is_active(file, target) else '0'
	}
	return string(choice)
}

@(private = "file")
brings_another_file :: proc(choice: string, known: []string) -> bool {
	next: for i in 0 ..< len(choice) {
		if choice[i] == '0' {
			continue
		}
		for other in known {
			if other[i] == '1' {
				continue next
			}
		}
		return true
	}
	return false
}

@(private = "file")
files_for_some_targets :: proc(search: ^Search, subject: ^Subject) -> (files: []^syntax.File, depends_on_system: bool) {
	if search.view.index == nil {
		return
	}
	importers := index.importers_of(search.view.index, subject.directory, context.temp_allocator)
	inactive := make([dynamic]^syntax.File)
	for path in index.inactive_files(search.view.index, context.temp_allocator) {
		if request.is_cancelled(search.ctx) {
			return
		}
		if snapshot.find_open_file(search.view, path) == nil {
			append_if_related(search, importers, &inactive, file_at(search, path))
		}
	}
	for file in search.view.open_files {
		if !index.is_active(file, search.view.settings.target) {
			append_if_related(search, importers, &inactive, file)
		}
	}
	for word in ([]string{"ODIN_OS", "ODIN_ARCH"}) {
		found, _ := snapshot.files_mentioning(search.view, word, context.temp_allocator)
		for file in found {
			depends_on_system ||= index.is_importer(importers, os.dir(file.path))
		}
	}
	return inactive[:], depends_on_system
}

@(private = "file")
append_if_related :: proc(search: ^Search, importers: index.Importers, files: ^[dynamic]^syntax.File, file: ^syntax.File) {
	if file == nil {
		return
	}
	is_related := index.is_importer(importers, os.dir(file.path))
	if !is_related {
		for imported in imports_of(search, file) {
			is_related ||= index.is_importer(importers, imported.directory)
		}
	}
	if is_related {
		append(files, file)
	}
}

visit_for_configuration :: proc(search: ^Search, subject: ^Subject, configuration: int, data: ^$T, each: proc(usage: ^Usage, data: ^T)) {
	visit_shared_files(search, subject, configuration, {data, (proc(usage: ^Usage, data: rawptr))(rawptr(each))})
}

@(private = "file")
visit_shared_files :: proc(search: ^Search, subject: ^Subject, configuration: int, visitor: Visitor) {
	target := search.view.settings.configurations[configuration].target
	for path in candidates(search, subject, subject.name) {
		if request.is_cancelled(search.ctx) {
			return
		}
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
		file := file_at(search, path)
		if file == nil || !index.is_active(file, target) {
			continue
		}
		places := places_to_check(subject, file, subject.name)
		if len(places) == 0 {
			continue
		}
		session := &world_for(search, configuration).session
		for occurrence in sema.occurrences_at(session, file, places, context.temp_allocator) {
			if occurrence.symbol != nil {
				report(occurrence, file, session, visitor)
			}
		}
		trim(search, file)
	}
}

@(private)
is_public_for_some_target :: proc(search: ^Search, name, directory: string) -> bool {
	found, _ := snapshot.files_mentioning(search.view, name, context.temp_allocator)
	for candidate in found {
		if os.dir(candidate.path) != directory {
			continue
		}
		if file := file_at(search, candidate.path); file != nil && sema.is_declared_publicly(file, name) {
			return true
		}
	}
	return false
}
