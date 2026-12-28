package files

import "../cancellation"
import "../syntax"
import "../trace"
import "../workspace"
import "core:os"
import "core:strings"

Walk :: struct {
	roots:    []string,
	excluded: []string,
	stop:     ^cancellation.Token,
	facts:    [dynamic]Fact,
	listed:   map[string]bool,
}

init_walk :: proc(walk: ^Walk, roots: []string = nil, excluded: []string = nil, stop: ^cancellation.Token = nil, allocator := context.allocator) {
	walk.roots = roots
	walk.excluded = excluded
	walk.stop = stop
	walk.facts = make([dynamic]Fact, allocator)
	walk.listed = make(map[string]bool, allocator)
}

list :: proc(walk: ^Walk, directory: string) -> (folders: []string) {
	if directory in walk.listed {
		return
	}
	allocator := walk.facts.allocator
	kept := strings.clone(directory, allocator)
	walk.listed[kept] = true
	found, inner, _ := workspace.list_directory(directory, excluded_in(walk, directory), allocator)
	stamped := make([]File_Fact, len(found), allocator)
	read_at := workspace.read_clock()
	count := 0
	for path in found {
		stamp := workspace.stamp_of(path) or_continue
		stamped[count] = {path, stamp, workspace.is_racy(stamp, read_at)}
		count += 1
	}
	append(&walk.facts, Fact{kept, true, stamped[:count], inner})
	return inner
}

scan :: proc(walk: ^Walk, directory: string) {
	if walk.stop != nil && cancellation.is_cancelled(walk.stop) || directory in walk.listed {
		return
	}
	for folder in list(walk, directory) {
		scan(walk, folder)
	}
}

gather :: proc(walk: ^Walk, root: ^Root, paths: []string) {
	trace.zone("files: gather changes")
	canonical := make(map[string]string, context.temp_allocator)
	for given in paths {
		path := workspace.canonical_path_of_change(&canonical, given, context.temp_allocator)
		trace.count(.Stats)
		if os.is_directory(path) {
			scan_again(walk, path)
		} else if listing(root, path) != nil && path not_in walk.listed {
			kept := strings.clone(path, walk.facts.allocator)
			walk.listed[kept] = true
			append(&walk.facts, Fact{directory = kept})
		}
		parent := workspace.directory_of(path)
		if is_skipped(walk, parent) {
			continue
		}
		trace.count(.Stats)
		if os.is_directory(parent) {
			for folder in list(walk, parent) {
				if listing(root, folder) == nil {
					scan(walk, folder)
				}
			}
		} else if listing(root, parent) != nil && parent not_in walk.listed {
			kept := strings.clone(parent, walk.facts.allocator)
			walk.listed[kept] = true
			append(&walk.facts, Fact{directory = kept})
		}
	}
}

@(private = "file")
scan_again :: proc(walk: ^Walk, directory: string) {
	if is_skipped(walk, directory) {
		return
	}
	scan(walk, directory)
}

@(private = "file")
excluded_in :: proc(walk: ^Walk, directory: string) -> []string {
	for root in walk.roots {
		if workspace.is_inside(directory, root) {
			return walk.excluded
		}
	}
	return nil
}

@(private = "file")
is_skipped :: proc(walk: ^Walk, directory: string) -> bool {
	for root in walk.roots {
		inside := workspace.inside_of(directory, root) or_continue
		if strings.has_prefix(inside, ".") || strings.contains(inside, "/.") || strings.contains(inside, `\.`) {
			return true
		}
		if workspace.is_excluded(walk.excluded, root, directory) {
			return true
		}
	}
	return false
}

scan_now :: proc(store: ^Store, directories: []string, excluded: []string = nil) -> ^Root {
	walk: Walk
	init_walk(&walk, directories, excluded, allocator = context.temp_allocator)
	for directory in directories {
		scan(&walk, directory)
	}
	empty := create_root(store)
	root, _ := apply(empty, walk.facts[:], true, context.temp_allocator)
	release(empty)
	return root
}

with_files :: proc(root: ^Root, edited: []^syntax.File) -> ^Root {
	next := root
	retain(next)
	for file in edited {
		following := fix_file(next, file)
		release(next)
		next = following
	}
	return next
}
