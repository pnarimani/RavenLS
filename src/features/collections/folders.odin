package collections

import "../../index"
import "../../request"
import "../../workspace"
import "core:os"
import "core:slice"
import "core:strings"

@(private)
Folder :: struct {
	path:        string,
	relative:    string,
	depth:       int,
	has_package: bool,
}

@(private)
find_folders :: proc(ctx: ^request.Context, name, inside, config_directory: string) -> []Folder {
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

	own_directory := workspace.directory_of(ctx.file.path)
	found := make([dynamic]Folder, context.temp_allocator)
	has_fitting := false
	for path, depth in depths {
		target, _ := os.join_path({path, inside}, context.temp_allocator)
		directory, has_package := locations[target]
		if target == own_directory || has_package && directory == own_directory {
			continue
		}
		relative := workspace.relative_path(config_directory, path)
		append(&found, Folder{path, relative if relative != "" else ".", depth, has_package})
		has_fitting ||= has_package
	}
	if has_fitting {
		kept := 0
		for folder in found {
			if folder.has_package {
				found[kept] = folder
				kept += 1
			}
		}
		resize(&found, kept)
	}
	slice.sort_by(found[:], proc(a, b: Folder) -> bool {
		return a.depth < b.depth || a.depth == b.depth && a.relative < b.relative
	})
	return found[:]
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
