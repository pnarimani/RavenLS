package compiler

import "../snapshot"
import "../trace"
import "../workspace"
import "core:os"
import "core:slice"

MAX_PACKAGES_PER_CHECK :: 64

@(private = "file")
Urgency :: enum {
	Open,
	Open_And_Broken,
	Script,
	Closed,
	Closed_And_Broken,
}

next_check :: proc(graph: ^Graph, view: ^snapshot.View, abilities: Abilities, allocator := context.temp_allocator) -> (check: Check, ok: bool) {
	checks := next_checks(graph, view, abilities, 1, allocator)
	if len(checks) == 0 {
		return
	}
	return checks[0], true
}

next_checks :: proc(graph: ^Graph, view: ^snapshot.View, abilities: Abilities, parallel: int, allocator := context.temp_allocator) -> []Check {
	trace.zone("compiler: next checks")
	trace.note("compiler: packages in graph", len(graph.nodes))
	context.allocator = allocator
	load_imported(graph, view)
	refresh_open_files(graph, view)
	refresh_tainted(graph)
	measure_distances(graph)
	groups: [Urgency][dynamic]^Node
	for _, node in graph.nodes {
		if node.state != .Wanted {
			continue
		}
		if !has_work(graph, node) {
			node.state = .Checked
			continue
		}
		append(&groups[urgency_of(node)], node)
	}
	for &nodes, urgency in groups {
		if len(nodes) == 0 {
			continue
		}
		slice.sort_by(nodes[:], proc(a, b: ^Node) -> bool {
			switch {
			case a.is_alone != b.is_alone:
				return a.is_alone
			case a.distance != b.distance:
				return a.distance < b.distance
			}
			return a.directory < b.directory
		})
		if drop_vanished(nodes[:min(MAX_PACKAGES_PER_CHECK, len(nodes))]) {
			return next_checks(graph, view, abilities, parallel, allocator)
		}
		checks := make([dynamic]Check)
		if urgency == .Script {
			append(&checks, Check{nodes = nodes[:1], single_file = unchecked_script(graph, nodes[0]).path})
			return checks[:]
		}
		limit := MAX_PACKAGES_PER_CHECK if .Several_Packages in abilities && !nodes[0].is_alone else 1
		for start := 0; start < len(nodes) && len(checks) < parallel; start += limit {
			taken := nodes[start:min(start + limit, len(nodes))]
			if start > 0 && (limit == 1 || drop_vanished(taken)) {
				break
			}
			packages := make([]string, len(taken))
			for node, i in taken {
				packages[i] = node.directory
			}
			append(&checks, Check{nodes = taken, packages = packages})
		}
		return checks[:]
	}
	return nil
}

finish_check :: proc(graph: ^Graph, view: ^snapshot.View, check: Check, broken_paths: []string) {
	trace.zone("compiler: finish check")
	if len(broken_paths) == 0 {
		forget_broken(graph, check)
	}
	if check.single_file != "" {
		if file := find_file(check.nodes[0], check.single_file); file != nil {
			file.is_checked = true
		}
		return
	}
	mark_broken(graph, view, broken_paths)
	is_explained := concerns_every_package(view, broken_paths)
	explains_failure: bool
	if len(broken_paths) > 0 && !is_explained {
		refresh_tainted(graph)
		explains_failure = slice.any_of_proc(check.nodes, proc(node: ^Node) -> bool {
			return node.is_tainted
		})
		is_explained = explains_failure
	}
	if len(broken_paths) > 0 && !is_explained && len(check.nodes) > 1 {
		for node in check.nodes {
			node.is_alone = true
		}
		return
	}
	for node in check.nodes {
		if explains_failure && !node.is_tainted {
			continue
		}
		if explains_failure && len(check.nodes) > 1 && node.is_open && !has_broken_file(node, broken_paths) {
			node.is_alone = true
			continue
		}
		node.state = .Checked
		node.is_package ||= len(broken_paths) == 0
		for &file in node.files {
			file.is_checked = true
		}
	}
}

@(private = "file")
mark_broken :: proc(graph: ^Graph, view: ^snapshot.View, paths: []string) {
	for path in paths {
		if !mark_broken_file(graph, path) {
			load_libraries(graph, view)
			mark_broken_file(graph, path)
		}
	}
}

@(private = "file")
mark_broken_file :: proc(graph: ^Graph, path: string) -> (is_known: bool) {
	for _, node in graph.nodes {
		if file := find_file(node, path); file != nil {
			file.is_broken = true
			file.is_rejected = !file.is_buildable
			is_known = true
		}
	}
	return
}

@(private = "file")
concerns_every_package :: proc(view: ^snapshot.View, broken_paths: []string) -> bool {
	runtime, _ := os.join_path({view.settings.odin_root, "base"}, context.temp_allocator)
	for path in broken_paths {
		if view.settings.odin_root != "" && workspace.is_inside(path, runtime) {
			return true
		}
	}
	return false
}

separate_programs :: proc(graph: ^Graph, view: ^snapshot.View, check: Check, paths: []string) -> (any_separated: bool) {
	if check.single_file != "" {
		return
	}
	for path in paths {
		node := find_node(graph, os.dir(path))
		if node == nil || node.is_package || node.is_script || !slice.contains(check.nodes, node) {
			continue
		}
		if holds_programs(saved_programs(graph, view, node)) {
			node.is_script = true
			any_separated = true
		}
	}
	return
}

@(private)
checked_alone :: proc(graph: ^Graph, broken_paths: []string) -> []string {
	if graph.checks_closed_programs {
		return broken_paths
	}
	alone := make([dynamic]string, context.temp_allocator)
	for path in broken_paths {
		if !holds_closed_file(graph, os.dir(path), broken_paths) {
			append(&alone, path)
		}
	}
	return alone[:]
}

@(private = "file")
holds_closed_file :: proc(graph: ^Graph, directory: string, paths: []string) -> bool {
	node := find_node(graph, directory)
	if node == nil {
		return false
	}
	for path in paths {
		if file := find_file(node, path); file != nil && !file.is_open {
			return true
		}
	}
	return false
}

@(private = "file")
drop_vanished :: proc(nodes: []^Node) -> (any_vanished: bool) {
	for node in nodes {
		if !os.is_directory(node.directory) {
			node.state = .Checked
			any_vanished = true
		}
	}
	return
}

has_broken_file :: proc(node: ^Node, broken_paths: []string) -> bool {
	for path in broken_paths {
		if os.dir(path) == node.directory {
			return true
		}
	}
	return false
}

@(private = "file")
urgency_of :: proc(node: ^Node) -> Urgency {
	switch {
	case node.is_script:
		return .Script
	case node.is_open:
		return .Open_And_Broken if node.is_tainted else .Open
	}
	return .Closed_And_Broken if node.is_tainted else .Closed
}

@(private = "file")
has_work :: proc(graph: ^Graph, node: ^Node) -> bool {
	if node.is_script {
		return unchecked_script(graph, node) != nil
	}
	return takes_part(node)
}

@(private = "file")
unchecked_script :: proc(graph: ^Graph, node: ^Node) -> ^Code_File {
	for &file in node.files {
		if file.is_included && (file.is_open || graph.checks_closed_programs) && !file.is_checked {
			return &file
		}
	}
	return nil
}
