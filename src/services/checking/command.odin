package checking

import "../../workspace"
import "core:os"
import "core:slice"
import "core:strings"

DEFAULT_MAX_ERRORS :: "-max-error-count:1000"

Ability :: enum {
	Json_Errors,
	Overlay,
	Several_Packages,
	Quiet_Defines,
}

Abilities :: bit_set[Ability]

Check :: struct {
	packages:    []string,
	single_file: string,
	overlay:     string,
	nodes:       []^Node,
}

@(private = "file")
FLAGS := [Ability]string {
	.Json_Errors      = "-json-errors",
	.Overlay          = "-overlay",
	.Several_Packages = "-workspace",
	.Quiet_Defines    = "-ignore-unused-defineables",
}

abilities_in :: proc(help: string) -> (abilities: Abilities) {
	rest := help
	for line in strings.split_lines_iterator(&rest) {
		flag := flag_name(strings.trim_space(line))
		for known, ability in FLAGS {
			if flag == known {
				abilities += {ability}
			}
		}
	}
	return
}

command_for :: proc(compiler: string, settings: ^workspace.Settings, abilities: Abilities, check: Check, allocator := context.allocator) -> []string {
	command := make([dynamic]string, allocator)
	append(&command, compiler, "check")
	if check.single_file != "" {
		append(&command, check.single_file, "-file")
	} else {
		append(&command, ..check.packages)
		if len(check.packages) > 1 {
			append(&command, FLAGS[.Several_Packages])
		}
	}
	append(&command, FLAGS[.Json_Errors], "-no-entry-point")
	if !slice.any_of_proc(settings.check_flags, limits_errors) {
		append(&command, DEFAULT_MAX_ERRORS)
	}
	if .Quiet_Defines in abilities {
		append(&command, FLAGS[.Quiet_Defines])
	}
	if check.overlay != "" {
		append(&command, strings.concatenate({FLAGS[.Overlay], ":", check.overlay}, allocator))
	}
	if settings.target.name != workspace.host_target().name {
		append(&command, strings.concatenate({"-target:", settings.target.name}, allocator))
	}
	for collection in settings.collections {
		if !is_built_in(collection.name) && os.is_directory(collection.path) {
			append(&command, strings.concatenate({"-collection:", collection.name, "=", collection.path}, allocator))
		}
	}
	for define in settings.defines {
		append(&command, strings.concatenate({"-define:", define.name, "=", define.value}, allocator))
	}
	for flag in settings.check_flags {
		if is_allowed(flag) && !slice.contains(command[:], flag) {
			append(&command, flag)
		}
	}
	return command[:]
}

@(private = "file")
is_allowed :: proc(flag: string) -> bool {
	name := flag_name(flag)
	switch name {
	case "-json-errors", "-overlay", "-no-entry-point", "-file", "-workspace", "-target", "-error-pos-style":
		return false
	case "-collection":
		collection, _, _ := strings.partition(flag[len(name) + 1:] if len(flag) > len(name) else "", "=")
		return !is_built_in(collection)
	}
	return !strings.has_prefix(name, "-show-") && !strings.has_prefix(name, "-export-")
}

@(private = "file")
limits_errors :: proc(flag: string) -> bool {
	return flag_name(flag) == "-max-error-count"
}

@(private = "file")
is_built_in :: proc(collection: string) -> bool {
	return collection == "base" || collection == "core" || collection == "vendor"
}

@(private = "file")
flag_name :: proc(flag: string) -> string {
	name, _, _ := strings.partition(flag, ":")
	return name
}
