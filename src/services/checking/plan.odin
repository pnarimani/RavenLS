package checking

import "../../snapshot"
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
	context.allocator = allocator
	load_imported(graph, view)
	refresh_open_files(graph, view)
	refresh_tainted(graph)
	groups: [Urgency][dynamic]^Node
	for _, node in graph.nodes {
		if node.state != .Wanted {
			continue
		}
		if !has_work(node) || !os.is_directory(node.directory) {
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
			return a.directory < b.directory
		})
		if urgency == .Script {
			check.nodes = nodes[:1]
			check.single_file = unchecked_script(nodes[0]).path
			return check, true
		}
		limit := MAX_PACKAGES_PER_CHECK if .Several_Packages in abilities else 1
		check.nodes = nodes[:min(limit, len(nodes))]
		packages := make([]string, len(check.nodes))
		for node, i in check.nodes {
			packages[i] = node.directory
		}
		check.packages = packages
		return check, true
	}
	return
}

finish_check :: proc(graph: ^Graph, check: Check, broken_paths: []string) {
	if check.single_file != "" {
		if file := find_file(check.nodes[0], check.single_file); file != nil {
			file.is_checked = true
		}
		return
	}
	for path in broken_paths {
		if node := find_node(graph, os.dir(path)); node != nil {
			if file := find_file(node, path); file != nil {
				file.is_broken = true
			}
		}
	}
	explains_failure: bool
	if len(broken_paths) > 0 {
		refresh_tainted(graph)
		explains_failure = slice.any_of_proc(check.nodes, proc(node: ^Node) -> bool {
			return node.is_tainted
		})
	}
	for node in check.nodes {
		if explains_failure && !node.is_tainted {
			continue
		}
		node.state = .Checked
		for &file in node.files {
			file.is_checked = true
		}
	}
}

@(private = "file")
urgency_of :: proc(node: ^Node) -> Urgency {
	switch {
	case is_script_folder(node):
		return .Script
	case node.is_open:
		return .Open_And_Broken if node.is_tainted else .Open
	}
	return .Closed_And_Broken if node.is_tainted else .Closed
}

@(private = "file")
has_work :: proc(node: ^Node) -> bool {
	if is_script_folder(node) {
		return unchecked_script(node) != nil
	}
	return slice.any_of_proc(node.files[:], proc(file: Code_File) -> bool {
		return file.is_included
	})
}

@(private = "file")
unchecked_script :: proc(node: ^Node) -> ^Code_File {
	for &file in node.files {
		if file.is_included && file.is_open && !file.is_checked {
			return &file
		}
	}
	return nil
}

@(private = "file")
is_script_folder :: proc(node: ^Node) -> bool {
	package_name: string
	entry_points := 0
	for file in node.files {
		if !file.is_included {
			continue
		}
		if package_name != "" && file.package_name != "" && file.package_name != package_name {
			return true
		}
		if file.package_name != "" {
			package_name = file.package_name
		}
		entry_points += int(file.declares_main)
	}
	return entry_points > 1
}
