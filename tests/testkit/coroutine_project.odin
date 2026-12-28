package testkit

import "../../src/arenas"
import "../../src/coroutines"
import "../../src/index"
import "../../src/snapshot"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

Coroutine_Project :: struct {
	files:    []Project_File,
	resolver: ^Resolver,
	indexes:  arenas.Pool,
}

Coroutine_Check :: struct {
	warnings:        int,
	procedures_read:  int,
}

open_coroutine_project :: proc(t: ^testing.T, source: string, loc := #caller_location) -> ^Coroutine_Project {
	context.allocator = context.temp_allocator
	marked := parse_or_report(t, source, loc)
	library, _ := parse_project(COROUTINE_LIBRARY)
	project := new(Coroutine_Project)
	project.files = slice.concatenate([][]Project_File{marked, library})
	directory := create_directory(project.files)
	configure_odin_root(directory, ODIN_ROOT)
	arenas.init(&project.indexes, index.ARENA_LIMITS)
	project.resolver = open_resolver(directory)
	index_project(project.resolver, project.files, &project.indexes)
	return project
}

close_coroutine_project :: proc(project: ^Coroutine_Project) {
	directory := strings.clone(project.resolver.directory, context.temp_allocator)
	close_resolver(project.resolver)
	arenas.destroy(&project.indexes)
	remove_directory(directory)
}

edit_coroutine_file :: proc(project: ^Coroutine_Project, path, text: string) {
	context.allocator = context.temp_allocator
	write_file(project.resolver.directory, path, text)
	for &file in project.files {
		if file.path == path {
			file.source.text = strings.clone(text)
		}
	}
	full, _ := os.join_path({project.resolver.directory, path}, context.temp_allocator)
	end_resolving(project.resolver)
	report_changes(project.resolver, full)
	begin_resolving(project.resolver)
	index_project(project.resolver, project.files, &project.indexes)
}

check_coroutine_file :: proc(project: ^Coroutine_Project, path: string) -> (check: Coroutine_Check) {
	context.allocator = context.temp_allocator
	resolver := project.resolver
	end_resolving(resolver)
	begin_resolving(resolver)
	full, _ := os.join_path({resolver.directory, path}, context.temp_allocator)
	file := snapshot.hold_file(&resolver.held, full)
	if file == nil {
		return
	}
	knowledge: coroutines.Knowledge
	reach := coroutines.reach_of(resolver.view.index)
	check.warnings = len(coroutines.find(&resolver.session, file, reach, knowledge = &knowledge))
	check.procedures_read = len(knowledge.bodies)
	return
}
