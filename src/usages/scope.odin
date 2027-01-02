package usages

import "../index"
import "../syntax"
import "../workspace"
import "core:os"
import "core:strings"

@(private)
Sight :: enum u8 {
	Everywhere,
	By_Import,
	Through_Imports,
}

@(private)
Scope :: struct {
	sight:    Sight,
	home:     string,
	open:     map[string]bool,
	packages: index.Importers,
	generic:  index.Importers,
}

@(private)
scope_of :: proc(search: ^Search, subject: ^Subject, home: string) -> ^Scope {
	for scope in search.scopes {
		if scope.home == home {
			return scope
		}
	}
	scope := new(Scope)
	scope.home = strings.clone(home)
	scope.sight = sight_of(search, subject, home)
	append(&search.scopes, scope)
	switch scope.sight {
	case .Everywhere:
	case .By_Import:
		for file in search.view.open_files {
			if index.is_path_importing(search.view.index, file.path, scope.home) || imports_any_of(search, file, scope) {
				scope.open[file.path] = true
			}
		}
	case .Through_Imports:
		reach_through_imports(search, scope)
		if search.seeks_doubts {
			scope.generic = index.packages_imported_by(search.view.index, scope.packages)
		}
	}
	return scope
}

@(private)
reach_through_imports :: proc(search: ^Search, scope: ^Scope) {
	scope.packages = index.packages_reaching(search.view.index, scope.home)
	for has_grown := true; has_grown; {
		has_grown = false
		for file in search.view.open_files {
			directory := os.dir(file.path)
			if !index.is_importer(scope.packages, directory) && imports_any_of(search, file, scope) {
				for key in index.packages_reaching(search.view.index, directory, context.temp_allocator) {
					scope.packages[key] = true
				}
				has_grown = true
			}
		}
	}
}

@(private)
can_see :: proc(scope: ^Scope, file: index.Indexed_File) -> bool {
	if scope.sight == .Everywhere {
		return true
	}
	directory := os.dir(file.path)
	if directory == scope.home {
		return true
	}
	if scope.sight == .By_Import {
		return index.is_importing(file, scope.home) || file.path in scope.open
	}
	return index.is_importer(scope.packages, directory) || file.is_generic && index.is_importer(scope.generic, directory)
}

@(private = "file")
sight_of :: proc(search: ^Search, subject: ^Subject, home: string) -> Sight {
	switch {
	case search.view.index == nil || subject.reach != .Workspace || is_known_everywhere(search, home):
		return .Everywhere
	case is_named_through_a_type(subject):
		return .Through_Imports
	case subject.standing.relation == .Itself && .Enum_Value not_in subject.flags:
		return .By_Import
	}
	return .Everywhere
}

@(private)
is_known_everywhere :: proc(search: ^Search, directory: string) -> bool {
	runtime_directory, is_resolved := workspace.resolve_import(search.view.settings, directory, "base:runtime", context.temp_allocator)
	return !is_resolved || workspace.is_inside(directory, os.dir(runtime_directory))
}

@(private = "file")
imports_any_of :: proc(search: ^Search, file: ^syntax.File, scope: ^Scope) -> bool {
	is_visible :: proc(scope: ^Scope, directory: string) -> bool {
		return directory == scope.home || scope.sight == .Through_Imports && index.is_importer(scope.packages, directory)
	}
	for imported in imports_of(search, file) {
		if is_visible(scope, imported.directory) {
			return true
		}
	}
	if len(syntax.errors(file)) == 0 {
		return false
	}
	for path in syntax.written_imports(file, context.temp_allocator) {
		directory := workspace.resolve_import(search.view.settings, os.dir(file.path), path, context.temp_allocator) or_continue
		if is_visible(scope, directory) {
			return true
		}
	}
	return false
}
