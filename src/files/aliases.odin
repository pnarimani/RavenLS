package files

import "../syntax"
import "../workspace"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"

use_aliases :: proc(store: ^Store, aliases: []workspace.Root_Alias) -> (is_changed: bool) {
	sync.guard(&store.mutex)
	if slice.equal(store.aliases[:], aliases) {
		return false
	}
	forget_aliases(store)
	for alias in aliases {
		append(&store.aliases, workspace.Root_Alias{strings.clone(alias.given, store.allocator), strings.clone(alias.canonical, store.allocator)})
	}
	return true
}

@(private)
forget_aliases :: proc(store: ^Store) {
	for alias in store.aliases {
		delete(alias.given, store.allocator)
		delete(alias.canonical, store.allocator)
	}
	clear(&store.aliases)
}

uri_in_editor :: proc(store: ^Store, path: string, allocator := context.allocator) -> string {
	sync.guard(&store.mutex)
	for alias in store.aliases {
		if given, is_moved := move_path(path, alias.canonical, alias.given, context.temp_allocator); is_moved {
			return workspace.uri_from_path(given, allocator)
		}
	}
	return workspace.uri_from_path(path, allocator)
}

directory_in_editor :: proc(store: ^Store, settings: ^workspace.Settings, file: ^syntax.File, allocator := context.allocator) -> string {
	given, is_file := workspace.path_from_uri(file.uri, context.temp_allocator)
	if is_file && given != file.path {
		spelled := with_canonical_root(store, given, context.temp_allocator)
		for root in settings.roots {
			if workspace.is_inside(spelled, root) {
				return workspace.directory_of(strings.clone(spelled, allocator))
			}
		}
	}
	return workspace.directory_of(file.path)
}

@(private = "file")
with_canonical_root :: proc(store: ^Store, path: string, allocator := context.allocator) -> string {
	sync.guard(&store.mutex)
	for alias in store.aliases {
		if canonical, is_moved := move_path(path, alias.given, alias.canonical, allocator); is_moved {
			return canonical
		}
	}
	return path
}

@(private = "file")
move_path :: proc(path, from, to: string, allocator := context.allocator) -> (moved: string, ok: bool) {
	rest := workspace.inside_of(path, from) or_return
	needs_separator := rest != "" && to[len(to) - 1] != '/' && to[len(to) - 1] != '\\'
	return strings.concatenate({to, os.Path_Separator_String if needs_separator else "", rest}, allocator), true
}
