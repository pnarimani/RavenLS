package workspace

import "../trace"
import "core:os"
import "core:strings"
import "core:time"
import "core:unicode"
import "core:unicode/utf8"

Config_Location :: struct {
	path:      string,
	directory: string,
	content:   string,
}

is_built_in_collection :: proc(name: string) -> bool {
	return name == "base" || name == "core" || name == "vendor"
}

is_collection_name :: proc(name: string) -> bool {
	first, _ := utf8.decode_rune(name)
	if first != '_' && !unicode.is_letter(first) || name == "_" || name == "system" || is_built_in_collection(name) {
		return false
	}
	for character in name {
		if unicode.is_control(character) || strings.contains_rune(`=:"\/`, character) {
			return false
		}
	}
	return strings.trim_space(name) == name
}

is_attribute_name :: proc(name: string) -> bool {
	for character, i in name {
		if character != '_' && !unicode.is_letter(character) && (i == 0 || !unicode.is_digit(character)) {
			return false
		}
	}
	return name != ""
}

locate_config :: proc(roots: []string, file_path: string, allocator := context.allocator) -> (config: Config_Location, ok: bool) {
	if content, directory, found := read_config(roots, allocator); found {
		return {join(directory, CONFIG_NAME, allocator), directory, string(content)}, true
	}
	directory: string
	for root in roots {
		if is_inside(file_path, root) && len(root) > len(directory) {
			directory = root
		}
	}
	if directory == "" {
		return
	}
	path := join(directory, CONFIG_NAME, allocator)
	trace.count(.Stats)
	if _, error := os.lstat(path, context.temp_allocator); error == nil {
		return
	}
	return {path, directory, EMPTY_CONFIG}, true
}

@(private = "file")
LONGEST_WAIT_TO_REPLACE :: 250 * time.Millisecond

write_config :: proc(path, content: string) -> (problem: string) {
	target := canonical_path(path, context.temp_allocator)
	permissions: Maybe(os.Permissions)
	trace.count(.Stats)
	if info, error := os.stat(target, context.temp_allocator); error == nil {
		if info.type == .Directory {
			return "a folder has this name"
		}
		if is_read_only(target, info) {
			return "the file is read-only"
		}
		permissions = info.mode
	}
	temporary, error := os.create_temp_file(directory_of(target), "." + CONFIG_NAME + "-*")
	if error != nil {
		return os.error_string(error)
	}
	name := strings.clone(os.name(temporary), context.temp_allocator)
	_, error = os.write_string(temporary, content)
	if error == nil {
		error = os.sync(temporary)
	}
	if close_error := os.close(temporary); error == nil {
		error = close_error
	}
	if kept, has_kept := permissions.?; has_kept && error == nil {
		error = os.chmod(name, kept)
	}
	if error == nil {
		error = replace_file(name, target)
	}
	if error != nil {
		_ = os.remove(name)
		return os.error_string(error)
	}
	return ""
}

@(private = "file")
replace_file :: proc(source, target: string) -> os.Error {
	started := time.tick_now()
	for {
		error := os.rename(source, target)
		may_be_held_open := ODIN_OS == .Windows && error == .Permission_Denied
		if !may_be_held_open || time.tick_since(started) > LONGEST_WAIT_TO_REPLACE {
			return error
		}
		time.sleep(time.Millisecond)
	}
}

@(private)
read_config :: proc(roots: []string, allocator := context.allocator) -> (content: []byte, directory: string, ok: bool) {
	for root in roots {
		trace.count(.Reads)
		data, error := os.read_entire_file(join(root, CONFIG_NAME, context.temp_allocator), allocator)
		if error == nil {
			return data, root, true
		}
	}
	return
}
