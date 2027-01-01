package files

import "../workspace"
import "core:os"
import "core:strings"

@(private)
is_watched_name :: proc(name: string) -> bool {
	return strings.has_suffix(name, ".odin") || name == workspace.CONFIG_NAME
}

@(private)
is_hidden_below :: proc(roots: []string, path: string) -> bool {
	for root in roots {
		if inside, is_inside := workspace.inside_of(path, root); is_inside {
			return strings.has_prefix(inside, ".") || strings.contains(inside, os.Path_Separator_String + ".")
		}
	}
	return false
}

outermost :: proc(directories: []string, allocator := context.allocator) -> []string {
	found := make([dynamic]string, allocator)
	for directory, i in directories {
		is_covered := false
		for other, k in directories {
			is_covered ||= k != i && workspace.is_inside(directory, other) && (directory != other || k < i)
		}
		if !is_covered {
			append(&found, directory)
		}
	}
	return found[:]
}
