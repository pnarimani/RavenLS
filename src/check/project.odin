package check

import "../compiler"
import "../workspace"
import "core:os"
import "core:slice"
import "core:strings"

Selected_Path :: struct {
	given:    string,
	path:     string,
	is_file:  bool,
	is_built: bool,
}

Selection :: struct {
	project: string,
	current: string,
	paths:   []Selected_Path,
	is_all:  bool,
}

@(private)
Contents :: struct {
	packages:        []workspace.Surveyed_Package,
	surroundings:    []workspace.Surveyed_Package,
	selected:        map[string]bool,
	nested_projects: []string,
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
	selection.current = current
	if len(given) == 0 {
		selection.project = project_of(current, current)
		selection.is_all = true
		return
	}
	selection.paths = make([]Selected_Path, len(given))
	for path, i in given {
		canonical := workspace.canonical_path(join(current, path, context.temp_allocator))
		selected := Selected_Path{path, canonical, !os.is_directory(canonical), false}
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
		selection.is_all ||= canonical == project
	}
	return
}

@(private)
find_contents :: proc(selection: Selection, settings: ^workspace.Settings, allocator := context.allocator) -> (contents: Contents, problem: string) {
	context.allocator = allocator
	packages := make([dynamic]workspace.Surveyed_Package)
	nested := make([dynamic]string)
	contents.selected = make(map[string]bool)
	known := make(map[string]bool, context.temp_allocator)
	places := selection.paths if len(selection.paths) > 0 else {{path = selection.project}}
	for place in places {
		directory := workspace.directory_of(place.path) if place.is_file else place.path
		is_empty, is_nested := true, false
		for pkg in workspace.survey_packages(directory, excluded = settings.excluded) {
			if place.is_file && pkg.directory != directory {
				continue
			}
			if inner := project_between(selection.project, pkg.directory); inner != "" {
				is_nested = true
				if !slice.contains(nested[:], inner) {
					append(&nested, inner)
				}
				continue
			}
			is_empty = false
			if pkg.directory not_in known {
				known[pkg.directory] = true
				append(&packages, pkg)
			}
			for file in pkg.files {
				if !place.is_file {
					contents.selected[file.path] = true
				}
			}
		}
		if place.is_file {
			contents.selected[place.path] = true
		}
		name := place.given if place.given != "" else "this project"
		if is_empty && is_nested {
			return {}, strings.concatenate({"All Odin code in ", name, " belongs to projects with their own " + workspace.CONFIG_NAME + ". Check them on their own."})
		}
		if is_empty {
			return {}, strings.concatenate({"There is no Odin code in ", name, "."})
		}
	}
	contents.packages = packages[:]
	contents.nested_projects = nested[:]
	if !selection.is_all {
		surroundings := make([dynamic]workspace.Surveyed_Package)
		for pkg in workspace.survey_packages(selection.project, excluded = settings.excluded) {
			if pkg.directory not_in known && project_between(selection.project, pkg.directory) == "" {
				append(&surroundings, pkg)
			}
		}
		contents.surroundings = surroundings[:]
	}
	return
}

@(private)
paths_in :: proc(contents: Contents) -> []string {
	paths := make([dynamic]string, context.temp_allocator)
	for packages in ([][]workspace.Surveyed_Package{contents.packages, contents.surroundings}) {
		for pkg in packages {
			for file in pkg.files {
				append(&paths, file.path)
			}
		}
	}
	return paths[:]
}

@(private)
is_shown :: proc(job: ^Job, path: string, related: []compiler.Related) -> bool {
	if path in job.selected {
		return true
	}
	is_left_out := is_excluded(job, path)
	for place in related {
		if place.path in job.selected {
			return true
		}
		is_left_out ||= is_excluded(job, place.path)
	}
	return job.selection.is_all && !is_left_out
}

@(private)
shown_path :: proc(job: ^Job, path: string) -> string {
	if !workspace.is_inside(path, job.selection.project) {
		return path
	}
	relative, is_reachable := workspace.relative_path(job.selection.current, path, job.allocator)
	return relative if is_reachable else path
}

@(private = "file")
is_excluded :: proc(job: ^Job, path: string) -> bool {
	project := job.selection.project
	directory := workspace.directory_of(path)
	return workspace.is_inside(path, project) && (workspace.is_excluded(job.settings.excluded, project, directory) || project_between(project, directory) != "")
}

@(private = "file")
project_between :: proc(project, directory: string) -> (inner: string) {
	if !workspace.is_inside(directory, project) {
		return ""
	}
	for folder := directory; len(folder) > len(project); folder = workspace.directory_of(folder) {
		if os.exists(join(folder, workspace.CONFIG_NAME, context.temp_allocator)) {
			inner = folder
		}
	}
	return
}

@(private)
join :: proc(directory, path: string, allocator := context.allocator) -> string {
	if os.is_absolute_path(path) {
		return strings.clone(path, allocator)
	}
	joined, _ := os.join_path({directory, path}, allocator)
	return joined
}
