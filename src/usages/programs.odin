package usages

import "../index"
import "../request"
import "../snapshot"
import "../syntax"
import "base:runtime"
import "core:strings"

packages_with_name :: proc(search: ^Search, directory, name: string) -> []string {
	named := make([dynamic]string)
	if search.view.index == nil {
		return nil
	}
	waiting := make([dynamic]string)
	seen := make(map[string]bool)
	importers := index.importers_of(search.view.index, directory)
	for found in index.packages(search.view.index, "") {
		if found.is_in_workspace && index.is_importer(importers, found.directory) {
			append(&waiting, found.directory)
		}
	}
	for len(waiting) > 0 && !request.is_cancelled(search.ctx) {
		visited := pop(&waiting)
		if visited in seen {
			continue
		}
		seen[visited] = true
		if is_named(search, visited, name, &waiting) && visited != directory {
			append(&named, visited)
		}
	}
	return named[:]
}

@(private = "file")
is_named :: proc(search: ^Search, directory, name: string, imported: ^[dynamic]string) -> (has_name: bool) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	Visit :: struct {
		search:   ^Search,
		imported: ^[dynamic]string,
		name:     string,
		has_name: bool,
	}
	visit := Visit{search, imported, name, false}
	for path in snapshot.package_files(search.view, directory) {
		snapshot.visit_file(search.files, path, &visit, proc(file: ^syntax.File, visit: ^Visit) {
			visit.has_name ||= syntax.tree(file).pkg_name == visit.name
			for found in imports_of(visit.search, file) {
				append(visit.imported, strings.clone(found.directory))
			}
		})
	}
	return visit.has_name
}
