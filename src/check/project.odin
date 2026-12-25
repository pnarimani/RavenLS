package check

import "../workspace"
import "core:os"
import "core:strings"

Selected_Path :: struct {
	given:   string,
	path:    string,
	is_file: bool,
}

Selection :: struct {
	project: string,
	paths:   []Selected_Path,
}

project_of :: proc(path, current: string, allocator := context.allocator) -> string {
	start := path if os.is_directory(path) else workspace.directory_of(path)
	for marker in ([]string{workspace.CONFIG_NAME, ".git"}) {
		previous: string
		for folder := start; folder != previous; folder = workspace.directory_of(folder) {
			if os.exists(join(folder, marker, context.temp_allocator)) {
				return strings.clone(folder, allocator)
			}
			previous = folder
		}
	}
	return strings.clone(current if workspace.is_inside(start, current) else start, allocator)
}

@(private)
select :: proc(given: []string, directory: string, allocator := context.allocator) -> (selection: Selection, problem: string) {
	context.allocator = allocator
	current := workspace.canonical_path(directory)
	if len(given) == 0 {
		selection.project = project_of(current, current)
		return
	}
	selection.paths = make([]Selected_Path, len(given))
	for path, i in given {
		canonical := workspace.canonical_path(join(current, path, context.temp_allocator))
		selected := Selected_Path{path, canonical, !os.is_directory(canonical)}
		if !os.exists(canonical) {
			return {}, strings.concatenate({path, " does not exist."})
		}
		if selected.is_file && !strings.has_suffix(canonical, ".odin") {
			return {}, strings.concatenate({path, " is not an Odin file."})
		}
		project := project_of(canonical, current)
		if i == 0 {
			selection.project = project
		} else if project != selection.project {
			return {}, strings.concatenate({path, " is not in the same project as ", given[0], ". Check them one after the other."})
		}
		selection.paths[i] = selected
	}
	return
}

@(private)
is_selected :: proc(selection: Selection, path: string) -> bool {
	for selected in selection.paths {
		if path == selected.path || !selected.is_file && workspace.is_inside(path, selected.path) {
			return true
		}
	}
	return len(selection.paths) == 0
}

@(private)
find_packages :: proc(selection: Selection, settings: ^workspace.Settings, allocator := context.allocator) -> (packages: []workspace.Surveyed_Package, problem: string) {
	found := make([dynamic]workspace.Surveyed_Package, allocator)
	known := make(map[string]bool, context.temp_allocator)
	add :: proc(found: ^[dynamic]workspace.Surveyed_Package, known: ^map[string]bool, directory: string, settings: ^workspace.Settings, only_this: bool) -> (is_empty: bool) {
		is_empty = true
		for pkg in workspace.survey_packages(directory, allocator = found.allocator, excluded = settings.excluded) {
			if only_this && pkg.directory != directory {
				continue
			}
			is_empty = false
			if pkg.directory not_in known {
				known[pkg.directory] = true
				append(found, pkg)
			}
		}
		return
	}

	if len(selection.paths) == 0 && add(&found, &known, selection.project, settings, false) {
		return nil, "There is no Odin code in this project."
	}
	for selected in selection.paths {
		directory := workspace.directory_of(selected.path) if selected.is_file else selected.path
		if add(&found, &known, directory, settings, selected.is_file) {
			return nil, strings.concatenate({"There is no Odin code in ", selected.given, "."}, allocator)
		}
	}
	return found[:], ""
}

@(private)
join :: proc(directory, path: string, allocator := context.allocator) -> string {
	if os.is_absolute_path(path) {
		return strings.clone(path, allocator)
	}
	joined, _ := os.join_path({directory, path}, allocator)
	return joined
}
