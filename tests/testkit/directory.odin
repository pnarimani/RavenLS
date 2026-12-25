package testkit

import "../../src/workspace"
import "core:fmt"
import "core:os"
import "core:strings"

@(private = "file")
LINK_ARROW :: " -> "

create_directory :: proc(files: []Project_File) -> string {
	created, error := os.make_directory_temp("", "ravenls-*", context.allocator)
	fmt.assertf(error == nil, "could not create a temporary directory: %v", error)
	root, _ := os.get_absolute_path(created, context.allocator)
	for file in files {
		if link, is_link, target := strings.partition(file.path, LINK_ARROW); is_link != "" {
			error = os.symlink(target, path_in(root, link, context.temp_allocator))
			fmt.assertf(error == nil, "could not link %s: %v", file.path, error)
		} else {
			write_file(root, file.path, file.source.text)
		}
	}
	return root
}

write_file :: proc(root, path, code: string) {
	full_path := path_in(root, path, context.temp_allocator)
	directory := os.dir(full_path)
	if !os.is_directory(directory) {
		error := os.make_directory_all(directory)
		fmt.assertf(error == nil, "could not create %s: %v", directory, error)
	}
	error := os.write_entire_file(full_path, code)
	fmt.assertf(error == nil, "could not write %s: %v", full_path, error)
}

read_file :: proc(root, path: string) -> string {
	code, error := os.read_entire_file(path_in(root, path, context.temp_allocator), context.allocator)
	return "" if error != nil else string(code)
}

read_absolute :: proc(path: string) -> string {
	code, error := os.read_entire_file(path, context.allocator)
	return "" if error != nil else string(code)
}

slashed :: proc(path: string, allocator := context.allocator) -> string {
	result, _ := strings.replace_all(path, `\`, "/", allocator)
	return result
}

remove_directory :: proc(root: string) {
	_ = os.remove_all(root)
}

path_in :: proc(root, path: string, allocator := context.allocator) -> string {
	full_path, _ := os.join_path({root, path}, allocator)
	return full_path
}

configure_odin_root :: proc(directory, root: string, settings := "") {
	config, _ := os.join_path({directory, workspace.CONFIG_NAME}, context.temp_allocator)
	fmt.assertf(!os.exists(config), "a project with its own %s has to set \"odin_root\" there", workspace.CONFIG_NAME)
	write_file(directory, workspace.CONFIG_NAME, odin_root_config(root, settings))
}

odin_root_config :: proc(root: string, settings := "") -> string {
	return fmt.tprintf(`{{"odin_root": %q%s%s}}`, root, ", " if settings != "" else "", settings)
}

fixture_root :: proc(allocator := context.allocator) -> string {
	root, _ := os.join_path({#directory, "..", "fixtures", "odin"}, allocator)
	return root
}

symbolic_links_unavailable :: proc() -> bool {
	return ODIN_OS == .Windows
}

posix_permissions_unavailable :: proc() -> bool {
	return ODIN_OS == .Windows
}
