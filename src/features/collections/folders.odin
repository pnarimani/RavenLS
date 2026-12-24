package collections

import "../../index"
import "../../request"
import "../../workspace"
import "core:os"
import "core:slice"
import "core:strings"

@(private)
Folder :: struct {
	path:       string,
	relative:   string,
	depth:      int,
	has_target: bool,
}

@(private = "file")
MOST_OFFERED :: 10

@(private = "file")
MOST_FILES_LOOKED_FOR :: 100

@(private)
find_folders :: proc(ctx: ^request.Context, name, inside: string, is_library: bool, config_directory: string) -> []Folder {
	settings := ctx.view.settings
	packages := index.packages(ctx.view.index, "", context.temp_allocator)
	locations := make(map[string]string, len(packages), context.temp_allocator)
	depths := make(map[string]int, context.temp_allocator)
	for pkg in packages {
		location := pkg.link if pkg.link != "" else pkg.directory
		locations[location] = pkg.directory
		locations[pkg.directory] = pkg.directory
		for root in settings.roots {
			if workspace.is_inside(location, root) {
				find_named(&depths, settings.excluded, location, root, name)
			}
		}
	}
	candidates := make([dynamic]Folder, 0, len(depths), context.temp_allocator)
	for path, depth in depths {
		append(&candidates, Folder{path = path, depth = depth})
	}
	slice.sort_by(candidates[:], proc(a, b: Folder) -> bool {
		return a.depth < b.depth || a.depth == b.depth && a.path < b.path
	})

	own_directory := workspace.directory_of(ctx.file.path)
	fitting := make([dynamic]Folder, context.temp_allocator)
	others := make([dynamic]Folder, context.temp_allocator)
	for &candidate, i in candidates {
		if len(fitting) == MOST_OFFERED || is_library && i == MOST_FILES_LOOKED_FOR {
			break
		}
		target, _ := os.join_path({candidate.path, inside}, context.temp_allocator)
		directory, is_package := locations[target]
		if target == own_directory || is_package && directory == own_directory {
			continue
		}
		candidate.has_target = workspace.exists(target) if is_library else is_package
		if candidate.has_target {
			append(&fitting, candidate)
		} else if len(others) < MOST_OFFERED {
			append(&others, candidate)
		}
	}

	offered := fitting[:] if len(fitting) > 0 else others[:]
	for &folder in offered {
		relative := workspace.relative_path(config_directory, folder.path)
		folder.relative = relative if relative != "" else "."
	}
	return offered
}

@(private = "file")
find_named :: proc(depths: ^map[string]int, excluded: []string, location, root, name: string) {
	start := strings.last_index_any(root, `/\`) + 1
	depth := -1
	for start < len(location) {
		length := strings.index_any(location[start:], `/\`)
		end := len(location) if length < 0 else start + length
		segment := location[start:end]
		if depth >= 0 && strings.has_prefix(segment, ".") {
			return
		}
		if segment == name {
			folder := location[:end]
			if known, is_known := depths[folder]; (!is_known || depth < known) && !workspace.is_excluded(excluded, root, folder) {
				depths[folder] = depth
			}
		}
		depth += 1
		start = end + 1
	}
}
