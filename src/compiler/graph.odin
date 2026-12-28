package compiler

import "../files"
import "../cancellation"
import "../snapshot"
import "../syntax"
import "../trace"
import "../workspace"
import "base:runtime"
import "core:hash/xxhash"
import "core:os"
import "core:slice"
import "core:strings"

State :: enum {
	Unchecked,
	Wanted,
	Checked,
}

Change :: enum {
	None,
	Changed,
	Removed,
}

Node :: struct {
	directory:       string,
	files:           [dynamic]Code_File,
	importers:       [dynamic]^Node,
	is_library:      bool,
	is_loaded:       bool,
	is_open:         bool,
	is_tainted:      bool,
	reports_library: bool,
	is_alone:        bool,
	is_script:       bool,
	is_package:      bool,
	is_discovered:   bool,
	seeks_importers: bool,
	state:           State,
	mark:            int,
	distance:        int,
}

Code_File :: struct {
	path:          string,
	fingerprint:   u64,
	package_name:  string,
	imports:       []^Node,
	declares_main: bool,
	is_included:   bool,
	is_buildable:  bool,
	is_open:       bool,
	is_broken:     bool,
	is_rejected:   bool,
	is_checked:    bool,
}

Graph :: struct {
	nodes:                  map[string]^Node,
	checks_closed_programs: bool,
	is_complete:            bool,
	is_walking:             bool,
	unwalked:               [dynamic]string,
	walked:                 map[string]bool,
	last_mark:              int,
	reader:                 workspace.Bulk_Reader,
	allocator:              runtime.Allocator,
}

init_graph :: proc(graph: ^Graph, allocator := context.allocator) {
	graph.allocator = allocator
	graph.nodes = make(map[string]^Node, allocator)
	workspace.init_bulk_reader(&graph.reader, allocator = allocator)
}

destroy_graph :: proc(graph: ^Graph) {
	forget_graph(graph)
	delete(graph.nodes)
	workspace.destroy_bulk_reader(&graph.reader)
}

forget_graph :: proc(graph: ^Graph) {
	for _, node in graph.nodes {
		for file in node.files {
			destroy_file(graph, file)
		}
		delete(node.files)
		delete(node.importers)
		delete(node.directory, graph.allocator)
		free(node, graph.allocator)
	}
	clear(&graph.nodes)
	end_walk(graph)
	graph.is_complete = false
}

update_file :: proc(graph: ^Graph, view: ^snapshot.View, path: string, uses_open_text: bool, is_edited := false) -> (change: Change) {
	trace.zone("compiler: update file", path)
	node := node_at(graph, view, os.dir(path))
	was_loaded := node.is_loaded
	load_node(graph, view, node)
	open_file := snapshot.find_open_file(view, path)
	restores_errors := is_edited && (open_file == nil || uses_open_text || is_saved(view, open_file))
	if open_file != nil && uses_open_text {
		change = record_file(graph, view, node, path, open_file.text)
	} else {
		change = record_from_disk(graph, view, node, path)
		if change == .None && !was_loaded && open_file == nil {
			change = .Removed if find_file(node, path) == nil else .Changed
		}
	}
	switch {
	case change != .None || restores_errors:
		load_imported(graph, view)
		want_importers(graph, node)
		node.seeks_importers = !graph.is_complete
	case open_file != nil:
		file := find_file(node, path)
		if file != nil && file.is_included && !file.is_checked && !node.is_library {
			node.state = .Wanted
		}
	}
	return
}

want_directory :: proc(graph: ^Graph, view: ^snapshot.View, directory: string) {
	node := node_at(graph, view, directory)
	load_node(graph, view, node)
	want(node)
}

want_importing :: proc(graph: ^Graph, view: ^snapshot.View, directories, candidates: []string) {
	for directory in candidates {
		load_node(graph, view, node_at(graph, view, directory))
	}
	load_imported(graph, view)
	mark := next_mark(graph)
	for directory in directories {
		node_at(graph, view, directory).mark = mark
	}
	mark_importers(graph, mark)
	for directory in candidates {
		if node := find_node(graph, directory); node.mark == mark {
			want(node)
		}
	}
}

complete_graph :: proc(graph: ^Graph, view: ^snapshot.View, stop: ^cancellation.Token = nil) -> bool {
	if graph.is_complete {
		return true
	}
	trace.zone("compiler: complete graph")
	if !graph.is_walking {
		begin_walk(graph, view.settings.roots)
	}
	for len(graph.unwalked) > 0 {
		if stop != nil && cancellation.is_cancelled(stop) {
			return false
		}
		directory := walk_next(graph, view) or_continue
		node := node_at(graph, view, directory)
		node.is_discovered = !node.is_loaded
		load_node(graph, view, node)
	}
	load_imported(graph, view)
	want_discovered_importers(graph)
	end_walk(graph)
	graph.is_complete = true
	return true
}

forget_uninteresting :: proc(graph: ^Graph, view: ^snapshot.View, allocator := context.allocator) -> []string {
	load_imported(graph, view)
	refresh_open_files(graph, view)
	mark := next_mark(graph)
	for _, node in graph.nodes {
		if node.is_open {
			node.mark = mark
		}
	}
	mark_importers(graph, mark)
	mark_imported(graph, mark)
	for _, node in graph.nodes {
		if node.mark != mark {
			forget_check(node)
			node.is_package = false
		}
	}
	return marked_directories(graph, mark, allocator)
}

covered_directories :: proc(graph: ^Graph, check: Check, allocator := context.allocator) -> []string {
	return marked_directories(graph, mark_compiled(graph, check), allocator)
}

reached_directories :: proc(graph: ^Graph, check: Check, allocator := context.allocator) -> []string {
	mark := mark_compiled(graph, check)
	directories := make([dynamic]string, allocator)
	for directory, node in graph.nodes {
		if node.mark == mark {
			append(&directories, directory)
		}
	}
	slice.sort(directories[:])
	return directories[:]
}

@(private = "file")
mark_compiled :: proc(graph: ^Graph, check: Check) -> int {
	mark := next_mark(graph)
	for node in check.nodes {
		if check.single_file == "" {
			node.mark = mark
			continue
		}
		for imported in find_file(node, check.single_file).imports {
			imported.mark = mark
		}
	}
	mark_imported(graph, mark)
	return mark
}

find_node :: proc(graph: ^Graph, directory: string) -> ^Node {
	return graph.nodes[directory]
}

find_file :: proc(node: ^Node, path: string) -> ^Code_File {
	for &file in node.files {
		if file.path == path {
			return &file
		}
	}
	return nil
}

@(private = "file")
FINGERPRINT_OF_NOTHING :: 1

fingerprint_of :: proc(code: string) -> u64 {
	return xxhash.XXH3_64(transmute([]byte)code) if code != "" else FINGERPRINT_OF_NOTHING
}

is_saved :: proc(view: ^snapshot.View, file: ^syntax.File) -> bool {
	saved, _ := files.read_saved(view.root, file.path)
	if saved == nil {
		return false
	}
	defer syntax.release(saved)
	return saved.text == file.text
}

@(private)
load_imported :: proc(graph: ^Graph, view: ^snapshot.View) {
	load_every_import(graph, view, false)
}

@(private)
load_libraries :: proc(graph: ^Graph, view: ^snapshot.View) {
	load_every_import(graph, view, true)
}

@(private = "file")
load_every_import :: proc(graph: ^Graph, view: ^snapshot.View, with_libraries: bool) {
	trace.zone("compiler: load every import")
	missing := make([dynamic]^Node, context.temp_allocator)
	for is_growing := true; is_growing; {
		clear(&missing)
		for _, node in graph.nodes {
			for file in node.files {
				for imported in file.imports {
					if !imported.is_loaded && (with_libraries || !imported.is_library) {
						append(&missing, imported)
					}
				}
			}
		}
		for node in missing {
			load_node(graph, view, node)
		}
		is_growing = len(missing) > 0
	}
}

@(private)
refresh_open_files :: proc(graph: ^Graph, view: ^snapshot.View) {
	trace.zone("compiler: refresh open files")
	for _, node in graph.nodes {
		node.is_open = false
		for &file in node.files {
			file.is_open = false
		}
	}
	for open_file in view.open_files {
		node := graph.nodes[os.dir(open_file.path)]
		if node == nil {
			continue
		}
		if file := find_file(node, open_file.path); file != nil {
			node.is_open = true
			file.is_open = true
			file.is_broken = len(syntax.errors(open_file)) > 0
		}
	}
}

@(private)
measure_distances :: proc(graph: ^Graph) {
	waiting := make([dynamic]^Node, context.temp_allocator)
	for _, node in graph.nodes {
		node.distance = 0 if node.is_open else max(int)
		if node.is_open {
			append(&waiting, node)
		}
	}
	for i := 0; i < len(waiting); i += 1 {
		for importer in waiting[i].importers {
			if importer.distance > waiting[i].distance + 1 {
				importer.distance = waiting[i].distance + 1
				append(&waiting, importer)
			}
		}
	}
}

@(private)
refresh_tainted :: proc(graph: ^Graph) {
	mark := next_mark(graph)
	for _, node in graph.nodes {
		if slice.any_of_proc(node.files[:], breaks_the_check) {
			node.mark = mark
		}
	}
	mark_importers(graph, mark)
	for _, node in graph.nodes {
		node.is_tainted = node.mark == mark
	}
}

@(private = "file")
breaks_the_check :: proc(file: Code_File) -> bool {
	return file.is_broken && file.is_buildable || file.is_rejected
}

@(private = "file")
node_at :: proc(graph: ^Graph, view: ^snapshot.View, directory: string) -> ^Node {
	if node, is_known := graph.nodes[directory]; is_known {
		return node
	}
	node := new(Node, graph.allocator)
	node.directory = strings.clone(directory, graph.allocator)
	node.files = make([dynamic]Code_File, graph.allocator)
	node.importers = make([dynamic]^Node, graph.allocator)
	node.is_library = workspace.is_library(view.settings, directory)
	graph.nodes[node.directory] = node
	return node
}

@(private = "file")
load_node :: proc(graph: ^Graph, view: ^snapshot.View, node: ^Node) {
	if node.is_loaded {
		return
	}
	node.is_loaded = true
	for path in snapshot.package_files(view, node.directory) {
		record_from_disk(graph, view, node, path)
	}
}

@(private)
saved_programs :: proc(graph: ^Graph, view: ^snapshot.View, node: ^Node) -> Programs {
	Search :: struct {
		view:    ^snapshot.View,
		project: string,
		seen:    Programs,
	}

	search := Search {
		view    = view,
		project = workspace.project_name_of(node.directory),
	}
	for file in node.files {
		workspace.visit_in_bulk(&graph.reader, file.path, &search, proc(file: ^syntax.File, search: ^Search) {
			target := search.view.settings.target
			header := read_header(file.text, target, context.temp_allocator, search.project)
			if workspace.is_package_file(os.base(file.path), target) {
				count_program(&search.seen, header)
			}
		})
	}
	return search.seen
}

@(private = "file")
record_from_disk :: proc(graph: ^Graph, view: ^snapshot.View, node: ^Node, path: string) -> Change {
	Reading :: struct {
		graph:  ^Graph,
		view:   ^snapshot.View,
		node:   ^Node,
		change: Change,
	}

	reading := Reading{graph, view, node, .None}
	exists := workspace.visit_in_bulk(&graph.reader, path, &reading, proc(file: ^syntax.File, reading: ^Reading) {
		reading.change = record_file(reading.graph, reading.view, reading.node, file.path, file.text)
	})
	if exists {
		return reading.change
	}
	for file, i in node.files {
		if file.path == path {
			disconnect(node, file)
			destroy_file(graph, file)
			ordered_remove(&node.files, i)
			node.is_script = false
			return .Removed
		}
	}
	return .None
}

@(private = "file")
record_file :: proc(graph: ^Graph, view: ^snapshot.View, node: ^Node, path, code: string) -> Change {
	fingerprint := fingerprint_of(code)
	file := find_file(node, path)
	if file != nil && file.fingerprint == fingerprint {
		return .None
	}
	header := read_header(code, view.settings.target, context.temp_allocator, workspace.project_name_of(node.directory))
	recorded := Code_File {
		path          = strings.clone(path, graph.allocator),
		fingerprint   = fingerprint,
		package_name  = strings.clone(header.package_name, graph.allocator),
		imports       = resolve_imports(graph, view, node.directory, header.imports),
		declares_main = header.declares_main,
		is_included   = header.is_included && workspace.is_package_file(os.base(path), view.settings.target),
		is_buildable  = header.is_buildable && workspace.is_package_file(os.base(path), view.settings.target),
	}
	was_buildable: bool
	if file == nil {
		append(&node.files, recorded)
		node.is_script = false
	} else {
		was_buildable = file.is_buildable
		if file.package_name != recorded.package_name || file.declares_main != recorded.declares_main {
			node.is_script = false
		}
		disconnect(node, file^)
		destroy_file(graph, file^)
		file^ = recorded
	}
	if recorded.is_buildable {
		for imported in recorded.imports {
			append(&imported.importers, node)
		}
	}
	return .Changed if was_buildable || recorded.is_buildable else .None
}

@(private = "file")
resolve_imports :: proc(graph: ^Graph, view: ^snapshot.View, directory: string, imports: []string) -> []^Node {
	nodes := make([dynamic]^Node, 0, len(imports), graph.allocator)
	for path in imports {
		imported := workspace.resolve_import(view.settings, directory, path, context.temp_allocator) or_continue
		append(&nodes, node_at(graph, view, imported))
	}
	return nodes[:]
}

@(private = "file")
want_importers :: proc(graph: ^Graph, changed: ^Node) {
	mark := next_mark(graph)
	changed.mark = mark
	mark_importers(graph, mark)
	for _, node in graph.nodes {
		if node.mark == mark {
			want(node)
		}
	}
}

@(private = "file")
want_discovered_importers :: proc(graph: ^Graph) {
	mark := next_mark(graph)
	for _, node in graph.nodes {
		if node.seeks_importers {
			node.mark = mark
			node.seeks_importers = false
		}
	}
	mark_importers(graph, mark)
	for _, node in graph.nodes {
		if node.mark == mark && node.is_discovered {
			want(node)
		}
		node.is_discovered = false
	}
}

@(private = "file")
begin_walk :: proc(graph: ^Graph, roots: []string) {
	graph.is_walking = true
	graph.unwalked = make([dynamic]string, graph.allocator)
	graph.walked = make(map[string]bool, graph.allocator)
	#reverse for root in roots {
		append(&graph.unwalked, strings.clone(root, graph.allocator))
	}
}

@(private = "file")
walk_next :: proc(graph: ^Graph, view: ^snapshot.View) -> (directory: string, holds_code: bool) {
	directory = pop(&graph.unwalked)
	if directory in graph.walked {
		delete(directory, graph.allocator)
		return "", false
	}
	graph.walked[directory] = true
	found := files.ensure_listing(view.root, directory)
	#reverse for folder in found.folders {
		if !workspace.is_excluded_folder(view.settings.excluded, os.base(folder), folder) {
			append(&graph.unwalked, strings.clone(folder, graph.allocator))
		}
	}
	return directory, len(found.entries) > 0
}

@(private = "file")
end_walk :: proc(graph: ^Graph) {
	if !graph.is_walking {
		return
	}
	for directory in graph.unwalked {
		delete(directory, graph.allocator)
	}
	delete(graph.unwalked)
	for directory in graph.walked {
		delete(directory, graph.allocator)
	}
	delete(graph.walked)
	graph.is_walking = false
}

@(private = "file")
want :: proc(node: ^Node) {
	if node.is_library || !node.is_loaded {
		return
	}
	forget_check(node)
	node.is_discovered = false
	node.state = .Wanted
}

@(private = "file")
forget_check :: proc(node: ^Node) {
	node.state = .Unchecked
	node.is_alone = false
	for &file in node.files {
		file.is_checked = false
	}
}

@(private)
takes_part :: proc(node: ^Node) -> bool {
	return slice.any_of_proc(node.files[:], proc(file: Code_File) -> bool {
		return file.is_included
	})
}

@(private = "file")
holds_code :: proc(node: ^Node) -> bool {
	return slice.any_of_proc(node.files[:], proc(file: Code_File) -> bool {
		return file.is_buildable
	})
}

@(private = "file")
next_mark :: proc(graph: ^Graph) -> int {
	graph.last_mark += 1
	return graph.last_mark
}

@(private = "file")
disconnect :: proc(node: ^Node, file: Code_File) {
	if !file.is_buildable {
		return
	}
	for imported in file.imports {
		if index, is_found := slice.linear_search(imported.importers[:], node); is_found {
			unordered_remove(&imported.importers, index)
		}
	}
}

@(private = "file")
mark_importers :: proc(graph: ^Graph, mark: int) {
	waiting := marked_nodes(graph, mark)
	for len(waiting) > 0 {
		for importer in pop(&waiting).importers {
			if importer.mark != mark {
				importer.mark = mark
				append(&waiting, importer)
			}
		}
	}
}

@(private = "file")
mark_imported :: proc(graph: ^Graph, mark: int) {
	waiting := marked_nodes(graph, mark)
	for len(waiting) > 0 {
		for file in pop(&waiting).files {
			for imported in file.imports {
				if imported.mark != mark {
					imported.mark = mark
					append(&waiting, imported)
				}
			}
		}
	}
}

@(private)
forget_broken :: proc(graph: ^Graph, check: Check) {
	mark := next_mark(graph)
	for node in check.nodes {
		if check.single_file == "" {
			node.mark = mark
			continue
		}
		if file := find_file(node, check.single_file); file != nil {
			file.is_broken = false
			file.is_rejected = false
			for imported in file.imports {
				imported.mark = mark
			}
		}
	}
	mark_imported(graph, mark)
	for node in marked_nodes(graph, mark) {
		for &file in node.files {
			file.is_broken = false
			file.is_rejected = false
		}
	}
}

@(private = "file")
marked_nodes :: proc(graph: ^Graph, mark: int) -> [dynamic]^Node {
	marked := make([dynamic]^Node, context.temp_allocator)
	for _, node in graph.nodes {
		if node.mark == mark {
			append(&marked, node)
		}
	}
	return marked
}

@(private = "file")
marked_directories :: proc(graph: ^Graph, mark: int, allocator := context.allocator) -> []string {
	directories := make([dynamic]string, allocator)
	for _, node in graph.nodes {
		if node.mark == mark && !node.is_library && holds_code(node) {
			append(&directories, strings.clone(node.directory, allocator))
		}
	}
	slice.sort(directories[:])
	return directories[:]
}

@(private = "file")
destroy_file :: proc(graph: ^Graph, file: Code_File) {
	delete(file.path, graph.allocator)
	delete(file.package_name, graph.allocator)
	delete(file.imports, graph.allocator)
}
