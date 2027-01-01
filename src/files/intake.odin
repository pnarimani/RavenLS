package files

import "../cancellation"
import "../tasks"
import "../trace"
import "../workspace"
import "core:slice"
import "core:strings"
import "core:sync"

Walk :: struct {
	roots:    []string,
	excluded: []string,
	stop:     ^cancellation.Token,
	facts:    [dynamic]Fact,
	listed:   map[string]bool,
	watcher:  ^Watcher,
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
	follow(walk.watcher, directory)
	read_at := workspace.read_clock()
	found, inner, is_readable := workspace.list_directory(directory, excluded_in(walk, directory), allocator)
	if !is_readable && workspace.is_folder(directory) {
		return
	}
	stamped := make([]File_Fact, len(found), allocator)
	for file, i in found {
		stamped[i] = {file.path, file.stamp, workspace.is_racy(file.stamp, read_at), false, false}
	}
	append(&walk.facts, Fact{kept, true, stamped, inner})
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

gather :: proc(walk: ^Walk, root: ^Root, paths: []string, rewritten: []bool = nil, lost: []bool = nil) -> (found: []string) {
	trace.zone("files: gather changes")
	canonical := make(map[string]string, context.temp_allocator)
	parents := make(map[string]bool, context.temp_allocator)
	found = make([]string, len(paths), walk.facts.allocator)
	for given, i in paths {
		path := workspace.canonical_path_of_change(&canonical, given, context.temp_allocator)
		found[i] = strings.clone(path, walk.facts.allocator)
		if i < len(lost) && lost[i] {
			verify_below(walk, root, path)
		}
		parent := workspace.directory_of(path)
		trace.count(.Stats)
		if workspace.is_folder(path) {
			if is_tracked(walk, root, parent) {
				scan_unless_skipped(walk, path)
			} else if listing(root, path) != nil || is_in_roots(walk, path) {
				list_and_scan_new(walk, root, path)
			}
		} else if listing(root, path) != nil {
			note_removed(walk, path)
		}
		if parent in parents {
			continue
		}
		parents[parent] = true
		if listing(root, parent) == nil && (!is_in_roots(walk, parent) || is_skipped(walk, parent)) {
			continue
		}
		trace.count(.Stats)
		if workspace.is_folder(parent) {
			list_and_scan_new(walk, root, parent)
		} else if listing(root, parent) != nil {
			note_removed(walk, parent)
		}
	}
	for path, i in found {
		if i < len(rewritten) && rewritten[i] {
			compare_content(walk, root, path)
		}
	}
	return
}

@(private = "file")
is_tracked :: proc(walk: ^Walk, root: ^Root, directory: string) -> bool {
	known := listing(root, directory)
	return known != nil && known.is_listed && !is_late(root.late, directory) || is_in_roots(walk, directory)
}

@(private = "file")
is_in_roots :: proc(walk: ^Walk, directory: string) -> bool {
	for root in walk.roots {
		if workspace.is_inside(directory, root) {
			return true
		}
	}
	return false
}

@(private = "file")
scan_unless_skipped :: proc(walk: ^Walk, directory: string) {
	if !is_skipped(walk, directory) {
		scan(walk, directory)
	}
}

@(private = "file")
note_removed :: proc(walk: ^Walk, directory: string) {
	if directory not_in walk.listed {
		kept := strings.clone(directory, walk.facts.allocator)
		walk.listed[kept] = true
		append(&walk.facts, Fact{directory = kept})
	}
}

@(private = "file")
list_and_scan_new :: proc(walk: ^Walk, root: ^Root, directory: string) {
	old := listing(root, directory)
	is_known := old != nil && old.is_listed
	for folder in list(walk, directory) {
		is_new := !slice.contains(old.folders, folder) if is_known else listing(root, folder) == nil
		if is_new && is_tracked(walk, root, directory) {
			scan(walk, folder)
		}
	}
	compare_racy(walk, root, directory)
}

@(private = "file")
compare_content :: proc(walk: ^Walk, root: ^Root, path: string) {
	directory := workspace.directory_of(path)
	known := listing(root, directory)
	if known == nil {
		return
	}
	index := find_entry(known.entries, path) or_else -1
	if index < 0 {
		return
	}
	hash, has_hash := hash_of(known.entries[index].content)
	if !has_hash || hashes_to(path, hash) {
		return
	}
	for fact in walk.facts {
		for &file in fact.files {
			if file.path == path {
				file.is_changed = true
			}
		}
	}
}

@(private = "file")
compare_racy :: proc(walk: ^Walk, root: ^Root, directory: string) {
	known := listing(root, directory)
	if known == nil {
		return
	}
	for fact in walk.facts {
		if fact.directory != directory {
			continue
		}
		for &found in fact.files {
			index := find_entry(known.entries, found.path) or_continue
			old := known.entries[index]
			hash, has_hash := hash_of(old.content)
			if old.is_racy && old.stamp == found.stamp {
				found.is_unchanged = !has_hash || hashes_to(found.path, hash)
			}
		}
	}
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

verify :: proc(walk: ^Walk, root: ^Root, includes_libraries := true, helpers: ^tasks.Pool = nil) {
	trace.zone("files: verify")
	directories := listed_directories(root, context.temp_allocator)
	if helpers == nil {
		verify_each(walk, root, directories, includes_libraries)
		return
	}
	check := Check {
		walk               = walk,
		root               = root,
		directories        = directories,
		includes_libraries = includes_libraries,
		parts              = make([]Walk, (len(directories) + DIRECTORIES_PER_PART - 1) / DIRECTORIES_PER_PART, context.temp_allocator),
	}
	tasks.spread(helpers, len(check.parts), &check, verify_part)
	merge_parts(&check)
}

@(private = "file")
verify_below :: proc(walk: ^Walk, root: ^Root, path: string) {
	trace.zone("files: verify below", path)
	below := make([dynamic]string, context.temp_allocator)
	for directory in listed_directories(root, context.temp_allocator) {
		if workspace.is_inside(directory, path) {
			append(&below, directory)
		}
	}
	verify_each(walk, root, below[:], true)
}

@(private = "file")
merge_parts :: proc(check: ^Check) {
	walk := check.walk
	placed := make(map[string]int, context.temp_allocator)
	for part, index in check.parts {
		own := directories_of_part(check, index)
		for fact in part.facts {
			if at, is_placed := placed[fact.directory]; is_placed {
				if slice.contains(own, fact.directory) {
					walk.facts[at] = fact
				}
			} else if fact.directory not_in walk.listed {
				placed[fact.directory] = len(walk.facts)
				walk.listed[fact.directory] = true
				append(&walk.facts, fact)
			}
		}
	}
}

@(private = "file")
directories_of_part :: proc(check: ^Check, index: int) -> []string {
	first := index * DIRECTORIES_PER_PART
	return check.directories[first:min(first + DIRECTORIES_PER_PART, len(check.directories))]
}

@(private = "file")
DIRECTORIES_PER_PART :: 16

@(private = "file")
Check :: struct {
	walk:               ^Walk,
	root:               ^Root,
	directories:        []string,
	includes_libraries: bool,
	parts:              []Walk,
}

@(private = "file")
verify_part :: proc(data: rawptr, index: int) {
	trace.zone("files: verify part")
	check := (^Check)(data)
	part := &check.parts[index]
	init_walk(part, check.walk.roots, check.walk.excluded, check.walk.stop, check.walk.facts.allocator)
	part.watcher = check.walk.watcher
	verify_each(part, check.root, directories_of_part(check, index), check.includes_libraries)
}

@(private = "file")
verify_each :: proc(walk: ^Walk, root: ^Root, directories: []string, includes_libraries: bool) {
	for directory in directories {
		if walk.stop != nil && cancellation.is_cancelled(walk.stop) {
			return
		}
		if !includes_libraries && !is_in_roots(walk, directory) {
			continue
		}
		trace.count(.Stats)
		if !workspace.is_folder(directory) {
			known := listing(root, directory)
			if is_late(root.late, directory) && len(known.entries) + len(known.folders) == 0 {
				continue
			}
			kept := strings.clone(directory, walk.facts.allocator)
			walk.listed[kept] = true
			append(&walk.facts, Fact{directory = kept})
			continue
		}
		list_and_scan_new(walk, root, directory)
	}
}

listed_directories :: proc(root: ^Root, allocator := context.allocator) -> []string {
	found := make([dynamic]string, allocator)
	for bucket in root.buckets {
		if bucket == nil {
			continue
		}
		for held in bucket.listings {
			if held.is_listed {
				append(&found, held.directory)
			}
		}
	}
	sync.guard(&root.late.mutex)
	for directory, held in root.late.listings {
		if held.is_listed {
			append(&found, strings.clone(directory, allocator))
		}
	}
	return found[:]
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
